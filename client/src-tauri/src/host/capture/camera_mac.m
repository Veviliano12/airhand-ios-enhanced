// macOS headless camera capture via AVFoundation (no local preview window on host).
// Outputs NV12 (420v) CVPixelBuffers directly for zero-copy VideoToolbox encoding.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

typedef void (*ah_cam_frame_cb)(void *ctx, CVPixelBufferRef pb);
typedef void (*ah_cam_error_cb)(void *ctx, const char *err);

static AVCaptureDevice *pick_camera_device(void) {
    // Prefer the Mac's own built-in camera so Continuity Camera (user's iPhone) is not chosen by default.
    AVCaptureDeviceDiscoverySession *builtin = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeBuiltInWideAngleCamera]
                              mediaType:AVMediaTypeVideo
                               position:AVCaptureDevicePositionUnspecified];
    if (builtin.devices.count > 0) {
        return builtin.devices.firstObject;
    }
    return [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
}

int ah_cam_available(void) {
    @autoreleasepool {
        return pick_camera_device() != nil ? 1 : 0;
    }
}

// 0 = not determined, 1 = authorized, 2 = denied/restricted
int ah_cam_auth_status(void) {
    @autoreleasepool {
        AVAuthorizationStatus st = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
        if (st == AVAuthorizationStatusAuthorized) return 1;
        if (st == AVAuthorizationStatusNotDetermined) return 0;
        return 2;
    }
}

// Synchronously request macOS Camera TCC access if not determined. Returns 1 if authorized.
int ah_cam_request_access(void) {
    @autoreleasepool {
        AVAuthorizationStatus st = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
        if (st == AVAuthorizationStatusAuthorized) return 1;
        if (st != AVAuthorizationStatusNotDetermined) return 0;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block BOOL granted = NO;
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL ok) {
            granted = ok;
            dispatch_semaphore_signal(sem);
        }];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 60LL * NSEC_PER_SEC));
        return granted ? 1 : 0;
    }
}

@interface AhCameraDelegate : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
    ah_cam_frame_cb frameCb;
    ah_cam_error_cb errorCb;
    void *ctx;
    _Atomic int stopped;
    AVCaptureSession *session;
    AVCaptureVideoDataOutput *output;
    dispatch_queue_t queue;
    id runtimeErrorObs;
    id interruptedObs;
}
@end

@implementation AhCameraDelegate

- (void)captureOutput:(AVCaptureOutput *)out
didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
       fromConnection:(AVCaptureConnection *)connection {
    (void)out;
    (void)connection;
    if (atomic_load(&self->stopped)) return;
    CVImageBufferRef pb = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!pb) return;
    if (CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
        return;
    }
    CFRetain(pb);
    self->frameCb(self->ctx, pb);
}

@end

static void *fail_str(char *buf, size_t len, NSString *msg) {
    if (buf && len > 0) {
        snprintf(buf, len, "%s", msg ? msg.UTF8String : "camera error");
    }
    return NULL;
}

void *ah_cam_start(int max_short,
                   ah_cam_frame_cb on_frame,
                   ah_cam_error_cb on_error,
                   void *ctx,
                   char *err_buf,
                   size_t err_len) {
    @autoreleasepool {
        AVCaptureDevice *device = pick_camera_device();
        if (!device) {
            return fail_str(err_buf, err_len, @"no_camera");
        }
        NSError *error = nil;
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
        if (!input) {
            return fail_str(err_buf, err_len, error ? error.localizedDescription : @"camera_input_failed");
        }

        AVCaptureSession *session = [[AVCaptureSession alloc] init];
        [session beginConfiguration];

        AVCaptureSessionPreset desired = (max_short > 0 && max_short < 720)
            ? AVCaptureSessionPreset640x480
            : AVCaptureSessionPreset1280x720;
        if ([session canSetSessionPreset:desired]) {
            session.sessionPreset = desired;
        } else if ([session canSetSessionPreset:AVCaptureSessionPresetHigh]) {
            session.sessionPreset = AVCaptureSessionPresetHigh;
        }

        if (![session canAddInput:input]) {
            [session commitConfiguration];
            return fail_str(err_buf, err_len, @"camera_cannot_add_input");
        }
        [session addInput:input];

        AVCaptureVideoDataOutput *output = [[AVCaptureVideoDataOutput alloc] init];
        output.alwaysDiscardsLateVideoFrames = YES;
        output.videoSettings = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        };
        if (![session canAddOutput:output]) {
            [session commitConfiguration];
            return fail_str(err_buf, err_len, @"camera_cannot_add_output");
        }
        [session addOutput:output];
        [session commitConfiguration];

        dispatch_queue_t queue = dispatch_queue_create("app.airhand.camera", DISPATCH_QUEUE_SERIAL);
        AhCameraDelegate *del = [[AhCameraDelegate alloc] init];
        del->frameCb = on_frame;
        del->errorCb = on_error;
        del->ctx = ctx;
        atomic_store(&del->stopped, 0);
        del->session = session;
        del->output = output;
        del->queue = queue;

        [output setSampleBufferDelegate:del queue:queue];

        __weak AhCameraDelegate *weakDel = del;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        del->runtimeErrorObs = [nc addObserverForName:AVCaptureSessionRuntimeErrorNotification
                                               object:session
                                                queue:nil
                                           usingBlock:^(NSNotification *note) {
            AhCameraDelegate *strong = weakDel;
            if (!strong || atomic_load(&strong->stopped)) return;
            NSError *e = note.userInfo[AVCaptureSessionErrorKey];
            const char *msg = e ? e.localizedDescription.UTF8String : "camera_runtime_error";
            strong->errorCb(strong->ctx, msg);
        }];
        del->interruptedObs = [nc addObserverForName:AVCaptureSessionWasInterruptedNotification
                                              object:session
                                               queue:nil
                                          usingBlock:^(NSNotification *note) {
            (void)note;
            AhCameraDelegate *strong = weakDel;
            if (!strong || atomic_load(&strong->stopped)) return;
            strong->errorCb(strong->ctx, "camera_interrupted");
        }];

        [session startRunning];
        if (!session.isRunning) {
            atomic_store(&del->stopped, 1);
            [output setSampleBufferDelegate:nil queue:NULL];
            [nc removeObserver:del->runtimeErrorObs];
            [nc removeObserver:del->interruptedObs];
            return fail_str(err_buf, err_len, @"camera_failed_to_start");
        }
        return (__bridge_retained void *)del;
    }
}

void ah_cam_stop(void *handle) {
    if (!handle) return;
    @autoreleasepool {
        AhCameraDelegate *del = (__bridge_transfer AhCameraDelegate *)handle;
        atomic_store(&del->stopped, 1);
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        if (del->runtimeErrorObs) {
            [nc removeObserver:del->runtimeErrorObs];
            del->runtimeErrorObs = nil;
        }
        if (del->interruptedObs) {
            [nc removeObserver:del->interruptedObs];
            del->interruptedObs = nil;
        }
        [del->output setSampleBufferDelegate:nil queue:NULL];
        [del->session stopRunning];
        // Drain any in-flight callback on the serial queue before ctx is freed by Rust.
        if (del->queue) {
            dispatch_sync(del->queue, ^{});
        }
    }
}

int ah_pasteboard_set_png(const void *bytes, size_t len) {
    if (!bytes || len == 0) return 0;
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:bytes length:len];
        if (!data) return 0;
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        BOOL ok = [pb setData:data forType:NSPasteboardTypePNG];
        return ok ? 1 : 0;
    }
}

// Check via macOS Accessibility (AXUIElement) whether the currently focused UI element is an editable text input.
int ah_focused_is_text_input(void) {
    @autoreleasepool {
        AXUIElementRef systemWide = AXUIElementCreateSystemWide();
        if (!systemWide) return 0;
        CFTypeRef focusedRef = NULL;
        AXError err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute, &focusedRef);
        CFRelease(systemWide);
        if (err != kAXErrorSuccess || !focusedRef) return 0;
        AXUIElementRef focused = (AXUIElementRef)focusedRef;

        int isInput = 0;
        CFTypeRef roleRef = NULL;
        NSString *role = nil;
        if (AXUIElementCopyAttributeValue(focused, kAXRoleAttribute, &roleRef) == kAXErrorSuccess && roleRef) {
            if (CFGetTypeID(roleRef) == CFStringGetTypeID()) {
                role = (__bridge NSString *)roleRef;
                if ([role isEqualToString:(__bridge NSString *)kAXTextFieldRole] ||
                    [role isEqualToString:(__bridge NSString *)kAXTextAreaRole] ||
                    [role isEqualToString:(__bridge NSString *)kAXComboBoxRole] ||
                    [role isEqualToString:@"AXSearchField"]) {
                    isInput = 1;
                }
            }
            CFRelease(roleRef);
        }
        if (!isInput) {
            CFTypeRef subroleRef = NULL;
            if (AXUIElementCopyAttributeValue(focused, kAXSubroleAttribute, &subroleRef) == kAXErrorSuccess && subroleRef) {
                if (CFGetTypeID(subroleRef) == CFStringGetTypeID()) {
                    NSString *sub = (__bridge NSString *)subroleRef;
                    if ([sub isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole] ||
                        [sub isEqualToString:(__bridge NSString *)kAXSecureTextFieldSubrole]) {
                        isInput = 1;
                    }
                }
                CFRelease(subroleRef);
            }
        }
        if (!isInput) {
            Boolean settable = false;
            if (AXUIElementIsAttributeSettable(focused, kAXSelectedTextAttribute, &settable) == kAXErrorSuccess && settable) {
                isInput = 1;
            }
        }
        CFRelease(focused);
        return isInput;
    }
}

// Returns official NSProcessInfo.thermalState mapped to 0..=3 (0=Nominal, 1=Fair, 2=Serious, 3=Critical).
int ah_thermal_state(void) {
    @autoreleasepool {
        switch ([NSProcessInfo processInfo].thermalState) {
            case NSProcessInfoThermalStateNominal: return 0;
            case NSProcessInfoThermalStateFair: return 1;
            case NSProcessInfoThermalStateSerious: return 2;
            case NSProcessInfoThermalStateCritical: return 3;
            default: return 0;
        }
    }
}

// Reads cumulative Mach host CPU ticks via host_statistics(HOST_CPU_LOAD_INFO) with zero privileges.
// Returns 1 on success, 0 on failure.
int ah_cpu_ticks(uint64_t *active_out, uint64_t *total_out) {
    if (!active_out || !total_out) return 0;
    host_cpu_load_info_data_t info;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    kern_return_t kr = host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)&info, &count);
    if (kr != KERN_SUCCESS) return 0;
    uint64_t user = (uint64_t)info.cpu_ticks[CPU_STATE_USER];
    uint64_t sys  = (uint64_t)info.cpu_ticks[CPU_STATE_SYSTEM];
    uint64_t nice = (uint64_t)info.cpu_ticks[CPU_STATE_NICE];
    uint64_t idle = (uint64_t)info.cpu_ticks[CPU_STATE_IDLE];
    uint64_t active = user + sys + nice;
    *active_out = active;
    *total_out = active + idle;
    return 1;
}
