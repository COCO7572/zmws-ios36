/****************************************************************************
 原生探针版 AppController（替换模板原版）
 目的：在完全不走 cocos GL 渲染的前提下，把启动每一步写到 Documents，
       并在屏幕上叠一个原生 UILabel 实时显示日志尾部（不依赖 OpenGL）。
 产物：Documents/ps_native.log（原生）、Documents/ps_boot.log（JS 写入）
 ****************************************************************************/

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES2/gl.h>
#import <signal.h>
#import <time.h>
#import <stdio.h>
#import <string.h>
#import <stdlib.h>
#import <fcntl.h>
#import <unistd.h>
#import <execinfo.h>

#import "cocos2d.h"
#import "AppController.h"
#import "AppDelegate.h"
#import "RootViewController.h"
#import "platform/ios/CCEAGLView-ios.h"

static char g_logpath[1024];
static UILabel *g_lbl = nil;

static NSString *PSDocs(void)
{
    NSString *home = NSHomeDirectory();
    NSString *docs = [home stringByAppendingPathComponent:@"Documents"];
    [[NSFileManager defaultManager] createDirectoryAtPath:docs
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return docs;
}

static NSString *PSNativeLog(void)
{
    return [PSDocs() stringByAppendingPathComponent:@"ps_native.log"];
}

extern "C" void PSLog(const char *msg)
{
    if (!msg) return;
    time_t t = time(NULL);
    struct tm tmv;
    localtime_r(&t, &tmv);
    char ts[32];
    strftime(ts, sizeof(ts), "%H:%M:%S", &tmv);
    NSString *line = [NSString stringWithFormat:@"[%s] %s\n", ts, msg];
    FILE *f = fopen([PSNativeLog() fileSystemRepresentation], "a");
    if (f) {
        fputs([line UTF8String], f);
        fflush(f);
        fclose(f);
    }
    NSLog(@"[PSN] %s", msg);
}

static void PSSigHandler(int sig)
{
    int fd = open(g_logpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        char buf[192];
        const char *nm = "?";
        if (sig == SIGSEGV) nm = "SIGSEGV";
        else if (sig == SIGABRT) nm = "SIGABRT";
        else if (sig == SIGBUS) nm = "SIGBUS";
        else if (sig == SIGILL) nm = "SIGILL";
        else if (sig == SIGFPE) nm = "SIGFPE";
        else if (sig == SIGTRAP) nm = "SIGTRAP";
        int n = snprintf(buf, sizeof(buf), "\n*** SIGNAL %d (%s) ***\n", sig, nm);
        if (n > 0) write(fd, buf, (size_t)n);
        fsync(fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void PSExcHandler(NSException *e)
{
    char buf[8192];
    NSString *cs = @"";
    @try {
        cs = [[e callStackSymbols] componentsJoinedByString:@"\n"];
    } @catch (NSException *ignored) {}
    snprintf(buf, sizeof(buf), "\n*** UNCAUGHT %s : %s\n%s\n",
             [[e name] UTF8String],
             [[e reason] UTF8String],
             [cs UTF8String]);
    int fd = open(g_logpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        write(fd, buf, strlen(buf));
        fsync(fd);
        close(fd);
    }
}

__attribute__((constructor)) static void PSBoot(void)
{
    @autoreleasepool {
        NSString *p = PSNativeLog();
        strncpy(g_logpath, [p fileSystemRepresentation], sizeof(g_logpath) - 1);
        g_logpath[sizeof(g_logpath) - 1] = 0;

        NSSetUncaughtExceptionHandler(&PSExcHandler);
        signal(SIGSEGV, PSSigHandler);
        signal(SIGABRT, PSSigHandler);
        signal(SIGBUS, PSSigHandler);
        signal(SIGILL, PSSigHandler);
        signal(SIGFPE, PSSigHandler);
        signal(SIGTRAP, PSSigHandler);

        PSLog("=== PS native probe boot ===");

        UIDevice *dev = [UIDevice currentDevice];
        NSString *info = [NSString stringWithFormat:@"iOS %@ | %@ | %@ | ptr=%d",
                                                   [dev systemVersion], [dev model], [dev name],
                                                   (int)(sizeof(void*) * 8)];
        PSLog([info UTF8String]);

        EAGLContext *c2 = nil;
        @try { c2 = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2]; }
        @catch (NSException *e) { PSLog("ES2 create THREW"); }
        PSLog(c2 ? "EAGLContext ES2 = OK" : "EAGLContext ES2 = nil (OpenGL ES2 不可用!)");

        EAGLContext *c3 = nil;
        @try { c3 = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3]; }
        @catch (NSException *e) { PSLog("ES3 create THREW"); }
        PSLog(c3 ? "EAGLContext ES3 = OK" : "EAGLContext ES3 = nil");

        BOOL setok = NO;
        @try { setok = [EAGLContext setCurrentContext:c2]; }
        @catch (NSException *e) { PSLog("setCurrentContext THREW"); }
        PSLog(setok ? "setCurrentContext(ES2) = YES" : "setCurrentContext(ES2) = NO");

        if (setok) {
            const char *ver = (const char *)glGetString(GL_VERSION);
            const char *ren = (const char *)glGetString(GL_RENDERER);
            NSString *s = [NSString stringWithFormat:@"GL_VERSION=%s | GL_RENDERER=%s",
                                                     ver ? ver : "(null)", ren ? ren : "(null)"];
            PSLog([s UTF8String]);
        }
    }
}

static void PSRefreshLabel(void)
{
    if (!g_lbl) return;
    NSMutableString *out = [NSMutableString string];
    @try {
        for (NSString *name in [NSArray arrayWithObjects:@"ps_native.log", @"ps_boot.log", nil]) {
            NSString *p = [PSDocs() stringByAppendingPathComponent:name];
            NSString *s = [NSString stringWithContentsOfFile:p
                                                    encoding:NSUTF8StringEncoding
                                                       error:NULL];
            if (s.length > 0) {
                [out appendFormat:@"== %@ ==\n", name];
                if (s.length > 900) s = [s substringFromIndex:s.length - 900];
                [out appendString:s];
                [out appendString:@"\n"];
            }
        }
    } @catch (NSException *e) {}
    if (out.length == 0) [out appendString:@"(日志尚未生成)"];
    if (out.length > 1800) out = (NSMutableString *)[out substringFromIndex:out.length - 1800];
    g_lbl.text = out;
}

@implementation AppController

static AppDelegate s_sharedApplication;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    PSLog("didFinishLaunching ENTER");

    @try {
        PSLog([NSString stringWithFormat:@"screen bounds=%@ scale=%.1f",
                                         NSStringFromCGRect([[UIScreen mainScreen] bounds]),
                                         [[UIScreen mainScreen] scale]].UTF8String);
    } @catch (NSException *e) {}

    window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    PSLog("window created");

    CCEAGLView *eaglView = nil;
    @try {
        eaglView = [CCEAGLView viewWithFrame:[window bounds]
                                 pixelFormat:kEAGLColorFormatRGBA8
                                 depthFormat:GL_DEPTH24_STENCIL8_OES
                          preserveBackbuffer:NO
                                  sharegroup:nil
                               multiSampling:NO
                             numberOfSamples:0];
    } @catch (NSException *e) {
        PSLog("CCEAGLView create THREW");
    }

    if (!eaglView) {
        PSLog("!!! CCEAGLView is nil — 创建 EAGLView 失败，后续必然黑屏/崩溃");
    } else {
        NSString *s = [NSString stringWithFormat:@"CCEAGLView ok class=%@", NSStringFromClass([eaglView class])];
        PSLog([s UTF8String]);
        [eaglView setMultipleTouchEnabled:YES];
        @try {
            id ctx = [eaglView valueForKey:@"context"];
            PSLog([[NSString stringWithFormat:@"eaglView.context=%@", ctx ? ctx : @"nil"] UTF8String]);
        } @catch (NSException *e) {
            PSLog("eaglView.context KVC failed");
        }
    }

    viewController = [[RootViewController alloc] initWithNibName:nil bundle:nil];
    viewController.wantsFullScreenLayout = YES;
    if (eaglView) viewController.view = eaglView;
    PSLog("RootViewController created");

    [window setRootViewController:viewController];
    [window makeKeyAndVisible];
    PSLog([[NSString stringWithFormat:@"window key=%d rootVC=%@ bounds=%@",
                                      (int)[window isKeyWindow],
                                      NSStringFromClass([[window rootViewController] class]),
                                      NSStringFromCGRect([window bounds])] UTF8String]);

    /* ---- 原生日志面板（不依赖 OpenGL） ---- */
    @try {
        CGRect b = [window bounds];
        CGRect f = CGRectMake(0, 0, b.size.width, b.size.height * 0.62);
        g_lbl = [[UILabel alloc] initWithFrame:f];
        g_lbl.numberOfLines = 0;
        g_lbl.lineBreakMode = NSLineBreakByCharWrapping;
        g_lbl.font = [UIFont fontWithName:@"Menlo" size:10] ?: [UIFont systemFontOfSize:10];
        g_lbl.textColor = [UIColor colorWithRed:0.2 green:1.0 blue:0.4 alpha:1.0];
        g_lbl.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.88];
        g_lbl.text = @"PS probe\n(等待日志)";
        [window addSubview:g_lbl];
        PSLog("native label attached");

        NSTimer *timer = [NSTimer timerWithTimeInterval:0.4
                                                repeats:YES
                                                  block:^(NSTimer *t) { PSRefreshLabel(); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];

        /* 25 秒后自动移除面板，若游戏正常则可继续操作 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @try {
                [g_lbl removeFromSuperview];
                PSLog("native label removed (25s)");
            } @catch (NSException *e) {}
        });
    } @catch (NSException *e) {
        PSLog("native label FAILED");
    }

    [[UIApplication sharedApplication] setStatusBarHidden:YES];

    PSLog("before createWithEAGLView");
    cocos2d::GLView *glview = NULL;
    if (eaglView) {
        @try {
            glview = cocos2d::GLViewImpl::createWithEAGLView(eaglView);
        } @catch (NSException *e) {
            PSLog("createWithEAGLView THREW");
        }
        PSLog(glview ? "createWithEAGLView ok" : "createWithEAGLView returned NULL");
        cocos2d::Director::getInstance()->setOpenGLView(glview);
        PSLog("setOpenGLView done");
    }

    PSLog("before Application::run()");
    cocos2d::Application::getInstance()->run();
    PSLog("after Application::run()");

    [window bringSubviewToFront:g_lbl];
    return YES;
}

- (void)applicationWillResignActive:(UIApplication *)application
{
    cocos2d::Director::getInstance()->pause();
}

- (void)applicationDidBecomeActive:(UIApplication *)application
{
    cocos2d::Director::getInstance()->resume();
}

- (void)applicationDidEnterBackground:(UIApplication *)application
{
    cocos2d::Application::getInstance()->applicationDidEnterBackground();
}

- (void)applicationWillEnterForeground:(UIApplication *)application
{
    cocos2d::Application::getInstance()->applicationWillEnterForeground();
}

- (void)applicationWillTerminate:(UIApplication *)application
{
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application
{
    cocos2d::Director::getInstance()->purgeCachedData();
}

@end
