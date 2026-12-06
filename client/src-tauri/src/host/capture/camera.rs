//! macOS 无预览窗口远程摄像头采集（AVFoundation -> NV12 CVPixelBuffer -> VideoToolbox GPU 零拷贝编码）。
//!
//! * 受控端不弹任何本地窗口，直接把摄像头画面编码发送给已配对的控制端；
//! * 严格遵守 macOS 相机权限（TCC）与系统硬件绿色指示灯；
//! * 托盘菜单实时显示传输状态，本机可随时一键中断；会话结束或退出时自动释放摄像头。

use std::sync::LazyLock;
use std::sync::atomic::{AtomicUsize, Ordering};
use tokio::sync::watch;

/// 摄像头是否正在向远程传输（驱动 Mac 托盘状态显示）
static ACTIVE_COUNT: AtomicUsize = AtomicUsize::new(0);
static ACTIVE_TX: LazyLock<watch::Sender<bool>> = LazyLock::new(|| watch::channel(false).0);
/// 本机托盘点击"立即关闭远程摄像头"时递增，通知所有会话退出摄像头模式
static STOP_TX: LazyLock<watch::Sender<u64>> = LazyLock::new(|| watch::channel(0).0);

pub fn is_active() -> bool {
    ACTIVE_COUNT.load(Ordering::Acquire) > 0
}

pub fn active_changes() -> watch::Receiver<bool> {
    ACTIVE_TX.subscribe()
}

pub fn stop_signals() -> watch::Receiver<u64> {
    STOP_TX.subscribe()
}

pub fn request_stop_all() {
    STOP_TX.send_modify(|n| *n = n.wrapping_add(1));
}

#[cfg(target_os = "macos")]
fn set_active_delta(delta: isize) {
    let prev = if delta > 0 {
        ACTIVE_COUNT.fetch_add(delta as usize, Ordering::AcqRel)
    } else {
        ACTIVE_COUNT.fetch_sub((-delta) as usize, Ordering::AcqRel)
    };
    let now = (prev as isize + delta) > 0;
    ACTIVE_TX.send_if_modified(|cur| {
        if *cur == now {
            false
        } else {
            *cur = now;
            true
        }
    });
}

#[cfg(target_os = "macos")]
mod imp {
    use std::ffi::{CStr, c_char, c_int, c_void};
    use std::ptr::NonNull;
    use std::sync::{Arc, Condvar, Mutex};
    use std::time::{Duration, Instant};

    use airhand_proto::session::CursorVisibility;
    use anyhow::{Result, bail};
    use objc2_core_foundation::CFRetained;
    use objc2_core_video::CVPixelBuffer;

    use crate::host::capture::{CaptureUpdate, Capturer, Frame, FramePool, GpuFrame, next_source};

    unsafe extern "C" {
        fn ah_cam_available() -> c_int;
        fn ah_cam_auth_status() -> c_int;
        fn ah_cam_request_access() -> c_int;
        fn ah_cam_start(
            max_short: c_int,
            on_frame: unsafe extern "C" fn(*mut c_void, *mut c_void),
            on_error: unsafe extern "C" fn(*mut c_void, *const c_char),
            ctx: *mut c_void,
            err_buf: *mut c_char,
            err_len: usize,
        ) -> *mut c_void;
        fn ah_cam_stop(handle: *mut c_void);
    }

    pub fn available() -> bool {
        unsafe { ah_cam_available() != 0 }
    }

    pub fn ensure_permission() -> Result<(), &'static str> {
        if !available() {
            return Err("no_camera");
        }
        match unsafe { ah_cam_auth_status() } {
            1 => Ok(()),
            0 => {
                if unsafe { ah_cam_request_access() } != 0 {
                    Ok(())
                } else {
                    Err("permission_denied")
                }
            }
            _ => Err("permission_denied"),
        }
    }

    #[derive(Default)]
    struct Inbox {
        st: Mutex<InboxState>,
        cv: Condvar,
    }

    #[derive(Default)]
    struct InboxState {
        buffer: Option<CFRetained<CVPixelBuffer>>,
        captured: Option<Instant>,
        stopped: Option<String>,
    }

    unsafe extern "C" fn on_frame(ctx: *mut c_void, pb: *mut c_void) {
        let Some(ptr) = NonNull::new(pb.cast::<CVPixelBuffer>()) else {
            return;
        };
        let retained = unsafe { CFRetained::from_raw(ptr) };
        let inbox = unsafe { &*(ctx as *const Inbox) };
        if let Ok(mut st) = inbox.st.lock() {
            st.buffer = Some(retained);
            st.captured = Some(Instant::now());
            inbox.cv.notify_all();
        }
    }

    unsafe extern "C" fn on_error(ctx: *mut c_void, err: *const c_char) {
        let msg = if err.is_null() {
            "camera_error".to_string()
        } else {
            unsafe { CStr::from_ptr(err) }.to_string_lossy().into_owned()
        };
        let inbox = unsafe { &*(ctx as *const Inbox) };
        if let Ok(mut st) = inbox.st.lock() {
            st.stopped = Some(msg);
            inbox.cv.notify_all();
        }
    }

    pub struct CameraCapturer {
        source: u64,
        handle: *mut c_void,
        inbox: Arc<Inbox>,
        first: bool,
    }

    unsafe impl Send for CameraCapturer {}

    impl CameraCapturer {
        pub fn open(max_short: u16) -> Result<Self> {
            ensure_permission().map_err(|e| anyhow::anyhow!("{e}"))?;
            let inbox = Arc::new(Inbox::default());
            let mut err_buf = [0 as c_char; 256];
            let ctx = Arc::as_ptr(&inbox) as *mut c_void;
            let handle = unsafe {
                ah_cam_start(
                    max_short as c_int,
                    on_frame,
                    on_error,
                    ctx,
                    err_buf.as_mut_ptr(),
                    err_buf.len(),
                )
            };
            if handle.is_null() {
                let err = unsafe { CStr::from_ptr(err_buf.as_ptr()) }
                    .to_string_lossy()
                    .into_owned();
                bail!("{err}");
            }
            super::set_active_delta(1);
            tracing::info!(max_short, "macOS headless camera capture opened");
            Ok(Self {
                source: next_source(),
                handle,
                inbox,
                first: true,
            })
        }
    }

    impl Drop for CameraCapturer {
        fn drop(&mut self) {
            if !self.handle.is_null() {
                unsafe { ah_cam_stop(self.handle) };
                self.handle = std::ptr::null_mut();
                super::set_active_delta(-1);
                tracing::info!("macOS headless camera capture stopped");
            }
        }
    }

    impl Capturer for CameraCapturer {
        fn next(
            &mut self,
            timeout: Duration,
            _pool: &mut FramePool,
            _draw: bool,
        ) -> Result<CaptureUpdate> {
            let (pb, captured) = {
                let st = self.inbox.st.lock().unwrap();
                let (mut st, _) = self
                    .inbox
                    .cv
                    .wait_timeout_while(st, timeout, |s| s.buffer.is_none() && s.stopped.is_none())
                    .unwrap();
                if let Some(err) = st.stopped.take() {
                    bail!("camera stopped: {err}");
                }
                (st.buffer.take(), st.captured.take())
            };
            let mut update = CaptureUpdate::default();
            if self.first {
                update.cursor_visibility = Some(CursorVisibility::Shown);
            }
            if let Some(pb) = pb {
                let gpu = GpuFrame::from_pixel_buffer(self.source, pb);
                let (w, h) = gpu.size();
                let mut frame = Frame::empty(w, h);
                if let Some(t) = captured {
                    frame.captured = t;
                }
                frame.gpu = Some(gpu);
                let frame = Arc::new(frame);
                update.frame = Some(frame);
                self.first = false;
            }
            Ok(update)
        }
    }
}

#[cfg(target_os = "macos")]
pub use imp::{CameraCapturer, available, ensure_permission};

#[cfg(not(target_os = "macos"))]
pub fn available() -> bool {
    false
}

#[cfg(not(target_os = "macos"))]
pub fn ensure_permission() -> Result<(), &'static str> {
    Err("unsupported")
}
