#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "ShotnixTestGuard.h"

// Keeps the tests out of the way of whoever is using the Mac. Loaded with the
// test bundle, before any test:
//
// - The app never comes to the front, so the keyboard stays where it is.
// - NSScreen.main is another display when there is one: tests that put a
//   window on "the" screen use that one.
// - A window that lands on the main display anyway (a selection covers every
//   display) is drawn fully clear and lets clicks through. The window server
//   is told directly, so the window's own alphaValue stays what the code set.

BOOL ShotnixTestsMayTakeTheForeground(void) {
    return [NSProcessInfo.processInfo.environment[@"SHOTNIX_FOREGROUND_TESTS"] isEqualToString:@"1"];
}

static void Replace(Class cls, SEL name, id (^make)(IMP original)) {
    Method method = class_getInstanceMethod(cls, name);
    if (!method) return;
    IMP original = method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(make(original));
    if (!class_addMethod(cls, name, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(method, replacement);
    }
}

static char AskedToIgnoreTheMouse;
static void (*SetIgnoresMouse)(id, SEL, BOOL);

static void SetServerAlpha(NSWindow *window, CGFloat alpha) {
    static int (*connection)(void);
    static int (*setAlpha)(int, int, float);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        connection = (int (*)(void))dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
        setAlpha = (int (*)(int, int, float))dlsym(RTLD_DEFAULT, "CGSSetWindowAlpha");
    });
    if (connection && setAlpha) setAlpha(connection(), (int)window.windowNumber, (float)alpha);
}

/// Hides a window that touches the main display, and gives it back once it
/// has left.
static void Conceal(NSWindow *window) {
    NSScreen *primary = NSScreen.screens.firstObject;
    if (!primary || window.windowNumber <= 0) return;
    NSNumber *asked = objc_getAssociatedObject(window, &AskedToIgnoreTheMouse);
    if (!NSIntersectsRect(window.frame, primary.frame)) {
        if (!asked) return;
        objc_setAssociatedObject(window, &AskedToIgnoreTheMouse, nil, OBJC_ASSOCIATION_RETAIN);
        SetIgnoresMouse(window, @selector(setIgnoresMouseEvents:), asked.boolValue);
        SetServerAlpha(window, window.alphaValue);
        return;
    }
    // Clicks go through, and the window still answers what the code set.
    if (!asked) {
        objc_setAssociatedObject(window, &AskedToIgnoreTheMouse, @(window.ignoresMouseEvents), OBJC_ASSOCIATION_RETAIN);
        SetIgnoresMouse(window, @selector(setIgnoresMouseEvents:), YES);
    }
    // The opening animation would put the alpha back.
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    SetServerAlpha(window, 0);
}

__attribute__((constructor)) static void ShotnixKeepTestsOutOfTheWay(void) {
    if (ShotnixTestsMayTakeTheForeground()) return;

    Replace(NSApplication.class, @selector(activateIgnoringOtherApps:), ^id(IMP original) {
        return ^(id app, BOOL ignoring) {};
    });
    Replace(NSApplication.class, NSSelectorFromString(@"activate"), ^id(IMP original) {
        return ^(id app) {};
    });
    Replace(object_getClass(NSScreen.class), @selector(mainScreen), ^id(IMP original) {
        return ^NSScreen *(id cls) {
            NSArray<NSScreen *> *screens = NSScreen.screens;
            return screens.count > 1 ? screens[1] : ((NSScreen *(*)(id, SEL))original)(cls, @selector(mainScreen));
        };
    });
    Replace(NSWindow.class, @selector(setIgnoresMouseEvents:), ^id(IMP original) {
        SetIgnoresMouse = (void (*)(id, SEL, BOOL))original;
        return ^(NSWindow *window, BOOL ignores) {
            if (objc_getAssociatedObject(window, &AskedToIgnoreTheMouse)) {
                objc_setAssociatedObject(window, &AskedToIgnoreTheMouse, @(ignores), OBJC_ASSOCIATION_RETAIN);
            } else {
                SetIgnoresMouse(window, @selector(setIgnoresMouseEvents:), ignores);
            }
        };
    });
    Replace(NSWindow.class, @selector(ignoresMouseEvents), ^id(IMP original) {
        return ^BOOL(NSWindow *window) {
            NSNumber *asked = objc_getAssociatedObject(window, &AskedToIgnoreTheMouse);
            return asked ? asked.boolValue : ((BOOL (*)(id, SEL))original)(window, @selector(ignoresMouseEvents));
        };
    });
    // A fade runs in the window server and would show the window half way:
    // a hidden window gets its last value at once.
    Replace(NSWindow.class, @selector(animator), ^id(IMP original) {
        return ^id(NSWindow *window) {
            if (objc_getAssociatedObject(window, &AskedToIgnoreTheMouse)) return window;
            return ((id (*)(id, SEL))original)(window, @selector(animator));
        };
    });
    // Alerts and panels reach the window server on their own: looked at again
    // all the time, whatever put them there.
    CFRunLoopTimerRef timer = CFRunLoopTimerCreateWithHandler(NULL, 0, 0.01, 0, 0, ^(CFRunLoopTimerRef _) {
        if (!NSApp) return;
        for (NSWindow *window in NSApp.windows) {
            if (window.isVisible) Conceal(window);
        }
    });
    CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopCommonModes);
    CFRelease(timer);

    for (NSString *name in @[@"orderFront:", @"makeKeyAndOrderFront:"]) {
        SEL selector = NSSelectorFromString(name);
        Replace(NSWindow.class, selector, ^id(IMP original) {
            return ^(NSWindow *window, id sender) {
                Conceal(window);
                ((void (*)(id, SEL, id))original)(window, selector, sender);
                Conceal(window);
            };
        });
    }
    Replace(NSWindow.class, @selector(orderFrontRegardless), ^id(IMP original) {
        return ^(NSWindow *window) {
            Conceal(window);
            ((void (*)(id, SEL))original)(window, @selector(orderFrontRegardless));
            Conceal(window);
        };
    });
    Replace(NSWindow.class, @selector(orderWindow:relativeTo:), ^id(IMP original) {
        return ^(NSWindow *window, NSWindowOrderingMode place, NSInteger other) {
            if (place != NSWindowOut) Conceal(window);
            ((void (*)(id, SEL, NSWindowOrderingMode, NSInteger))original)(window, @selector(orderWindow:relativeTo:), place, other);
            if (place != NSWindowOut) Conceal(window);
        };
    });
    Replace(NSWindow.class, @selector(setAlphaValue:), ^id(IMP original) {
        return ^(NSWindow *window, CGFloat alpha) {
            ((void (*)(id, SEL, CGFloat))original)(window, @selector(setAlphaValue:), alpha);
            Conceal(window);
        };
    });
    Replace(NSWindow.class, @selector(setFrame:display:), ^id(IMP original) {
        return ^(NSWindow *window, NSRect frame, BOOL display) {
            ((void (*)(id, SEL, NSRect, BOOL))original)(window, @selector(setFrame:display:), frame, display);
            Conceal(window);
        };
    });
    Replace(NSWindow.class, @selector(setFrameOrigin:), ^id(IMP original) {
        return ^(NSWindow *window, NSPoint origin) {
            ((void (*)(id, SEL, NSPoint))original)(window, @selector(setFrameOrigin:), origin);
            Conceal(window);
        };
    });
}
