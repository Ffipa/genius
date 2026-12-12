//
//  GeniusHack.m
//  ────────────────────────────────────────────────────────────
//  ملف واحد (dylib) يسوي ثلاث شغلات عند حقنه في أي IPA:
//
//   1) يفتح المميزات المدفوعة   (StoreKit + NSUserDefaults + فحص الإيصال)
//   2) يخنق أي رسالة حقوق/ترحيب موجودة أصلاً — حتى المشفّرة،
//      لأن الخنق يصير وقت العرض مو وقت التخزين
//   3) يعرض بصمتك:  cracked by / GeniusHack / @ffipa
//
//  البناء:  build.sh     الحقن: inject.sh     الإعدادات: com.geniushack.gh.plist
//  ────────────────────────────────────────────────────────────
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <stdlib.h>

// ════════════════════════════════════════════════════════════
#pragma mark - تصريحات مسبقة
// ════════════════════════════════════════════════════════════

@protocol GHStoreObserver <NSObject>
- (void)paymentQueue:(id)queue updatedTransactions:(NSArray *)transactions;
- (void)paymentQueueRestoreCompletedTransactionsFinished:(id)queue;
@end

static NSInteger GH_TxnPurchased(id self, SEL _cmd);
static id        GH_Nil(id self, SEL _cmd);
static BOOL      GH_Yes(id self, SEL _cmd);

// ════════════════════════════════════════════════════════════
#pragma mark - 0) الإعدادات
// ════════════════════════════════════════════════════════════

static NSString *const GH_CFG_PATH = @"/var/mobile/Library/Preferences/com.geniushack.gh.plist";

// تاق على كل فيو نسويها نحن — عشان الكانس ما ياكل بصمتنا
static const NSInteger GH_OWN = 0x47484B31;

static NSDictionary *GH_CfgDict(void) {
    static NSDictionary *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *raw = [NSDictionary dictionaryWithContentsOfFile:GH_CFG_PATH];
        d = [raw isKindOfClass:[NSDictionary class]] ? raw : @{};
    });
    return d;
}

static BOOL GH_CfgBool(NSString *key, BOOL def) {
    id v = GH_CfgDict()[key];
    return v ? [v boolValue] : def;
}

static double GH_CfgDouble(NSString *key, double def) {
    id v = GH_CfgDict()[key];
    return v ? [v doubleValue] : def;
}

static NSString *GH_CfgStr(NSString *key, NSString *def) {
    id v = GH_CfgDict()[key];
    return [v isKindOfClass:[NSString class]] ? v : def;
}

static NSArray *GH_CfgArr(NSString *key) {
    id v = GH_CfgDict()[key];
    return [v isKindOfClass:[NSArray class]] ? v : @[];
}

// ════════════════════════════════════════════════════════════
#pragma mark - 1) أدوات
// ════════════════════════════════════════════════════════════

static BOOL GH_HasText(id s) {
    return [s isKindOfClass:[NSString class]] && [(NSString *)s length] > 0;
}

static IMP GH_Swz(Class cls, SEL sel, IMP newImp) {
    if (!cls || !sel || !newImp) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    return method_setImplementation(m, newImp);
}

static IMP GH_SwzCls(Class cls, SEL sel, IMP newImp) {
    if (!cls || !sel || !newImp) return NULL;
    Method m = class_getClassMethod(cls, sel);
    if (!m) return NULL;
    return method_setImplementation(m, newImp);
}

static void GH_Safe(void (^block)(void)) {
    @try { if (block) block(); }
    @catch (__unused NSException *e) { }
}

static UIWindow *GH_KeyWindow(void) {
    if (@available(iOS 13.0, *)) {
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                if (w.isKeyWindow && !w.hidden) return w;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIWindow *kw = [UIApplication sharedApplication].keyWindow;
    if (kw) return kw;
    return [UIApplication sharedApplication].windows.firstObject;
#pragma clang diagnostic pop
}

// ════════════════════════════════════════════════════════════
#pragma mark - 2) فتح المميزات
// ════════════════════════════════════════════════════════════

static BOOL GH_IsPremiumKey(NSString *key) {
    if (!GH_HasText(key)) return NO;
    NSString *s = [(NSString *)key lowercaseString];

    static NSArray<NSString *> *pats;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pats = @[
            @"premium", @"ispro", @"proversion", @"pro_version", @"vip",
            @"unlock", @"purchased", @"subscri", @"adfree", @"ad_free",
            @"noads", @"no_ads", @"removeads", @"remove_ads",
            @"isfull", @"fullversion", @"full_version", @"lifetime",
            @"entitle", @"ispaid", @"paiduser", @"isplus", @"prime",
            @"upgrade", @"unlimited"
        ];
    });
    for (NSString *p in pats) if ([s containsString:p]) return YES;
    return NO;
}

// ── NSUserDefaults ────────────────────────────────────────
static BOOL (*o_udBool)(id, SEL, NSString *);
static BOOL n_udBool(id self, SEL _cmd, NSString *key) {
    if (GH_CfgBool(@"Crack", YES) && GH_IsPremiumKey(key)) return YES;
    return o_udBool ? o_udBool(self, _cmd, key) : NO;
}

static id (*o_udObj)(id, SEL, NSString *);
static id n_udObj(id self, SEL _cmd, NSString *key) {
    if (GH_CfgBool(@"Crack", YES) && GH_IsPremiumKey(key)) {
        id cur = o_udObj ? o_udObj(self, _cmd, key) : nil;
        if (!cur) return @YES;
        if ([cur respondsToSelector:@selector(boolValue)] && ![cur boolValue]) return @YES;
        return cur;
    }
    return o_udObj ? o_udObj(self, _cmd, key) : nil;
}

// يمر على مفاتيح التطبيق ويقلب مفاتيح الشراء إلى YES
static void GH_PrimeDefaults(void) {
    if (!GH_CfgBool(@"Crack", YES)) return;
    GH_Safe(^{
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *all = [ud dictionaryRepresentation];
        for (NSString *k in all) {
            if (!GH_IsPremiumKey(k)) continue;
            id v = all[k];
            if ([v isKindOfClass:[NSNumber class]] && ![v boolValue]) [ud setBool:YES forKey:k];
        }
        [ud synchronize];
    });
    for (NSString *sn in GH_CfgArr(@"ExtraSuites")) {
        if (![sn isKindOfClass:[NSString class]]) continue;
        GH_Safe(^{
            NSUserDefaults *s = [[NSUserDefaults alloc] initWithSuiteName:sn];
            NSDictionary *sa = [s dictionaryRepresentation];
            for (NSString *k in sa) {
                if (GH_IsPremiumKey(k) && [sa[k] isKindOfClass:[NSNumber class]] && ![sa[k] boolValue]) {
                    [s setBool:YES forKey:k];
                }
            }
            [s synchronize];
        });
    }
}

// ── StoreKit: معاملة وهمية ناجحة ──────────────────────────
static void GH_PostTransactions(id queue, id payment, NSInteger state) {
    Class txnCls = objc_getClass("SKPaymentTransaction");
    if (!txnCls) return;

    id txn = [[txnCls alloc] init];
    GH_Safe(^{
        [txn setValue:@(state) forKey:@"transactionState"];
        if (payment) [txn setValue:payment forKey:@"payment"];
        [txn setValue:[[NSUUID UUID] UUIDString] forKey:@"transactionIdentifier"];
        [txn setValue:[NSDate date] forKey:@"transactionDate"];
    });

    NSArray *observers = nil;
    GH_Safe(^{ observers = [queue valueForKey:@"observers"]; });
    if (![observers isKindOfClass:[NSArray class]]) observers = @[];

    for (id ob in [observers copy]) {
        id<GHStoreObserver> o = (id<GHStoreObserver>)ob;
        if (![o respondsToSelector:@selector(paymentQueue:updatedTransactions:)]) continue;
        GH_Safe(^{ [o paymentQueue:queue updatedTransactions:@[txn]]; });
    }
}

static void (*o_addPayment)(id, SEL, id);
static void n_addPayment(id self, SEL _cmd, id payment) {
    if (!GH_CfgBool(@"Crack", YES)) {
        if (o_addPayment) o_addPayment(self, _cmd, payment);
        return;
    }
    // نخنق الطلب الحقيقي ونرسل نجاح فوراً
    id queue = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ GH_PostTransactions(queue, payment, 1); });
}

static void (*o_restore)(id, SEL);
static void n_restore(id self, SEL _cmd) {
    if (!GH_CfgBool(@"Crack", YES)) {
        if (o_restore) o_restore(self, _cmd);
        return;
    }
    id queue = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        GH_PostTransactions(queue, nil, 3); // Restored
        NSArray *observers = nil;
        GH_Safe(^{ observers = [queue valueForKey:@"observers"]; });
        if (![observers isKindOfClass:[NSArray class]]) observers = @[];
        for (id ob in [observers copy]) {
            id<GHStoreObserver> o = (id<GHStoreObserver>)ob;
            if (![o respondsToSelector:@selector(paymentQueueRestoreCompletedTransactionsFinished:)]) continue;
            GH_Safe(^{ [o paymentQueueRestoreCompletedTransactionsFinished:queue]; });
        }
    });
}

static void (*o_finishTxn)(id, SEL, id);
static void n_finishTxn(id self, SEL _cmd, id txn) {
    if (o_finishTxn) o_finishTxn(self, _cmd, txn);
}

// ── فحص الإيصال المحلي → YES ──────────────────────────────
static BOOL GH_Yes(id self, SEL _cmd) { return YES; }
static NSInteger GH_TxnPurchased(id self, SEL _cmd) { return 1; }
static id GH_Nil(id self, SEL _cmd) { return nil; }

static BOOL GH_NameHint(NSString *s) {
    return [s containsString:@"receipt"] || [s containsString:@"valid"] ||
           [s containsString:@"verif"]   || [s containsString:@"entitle"] ||
           [s containsString:@"purchased"] || [s containsString:@"isactive"] ||
           [s containsString:@"unlock"]  || [s containsString:@"ispro"] ||
           [s containsString:@"ispremium"];
}

static void GH_HookReceiptChecks(void) {
    if (!GH_CfgBool(@"Crack", YES)) return;

    int total = objc_getClassList(NULL, 0);
    if (total <= 0) return;

    Class *list = (Class *)calloc((size_t)total, sizeof(Class));
    if (!list) return;
    total = objc_getClassList(list, total);

    NSArray<NSString *> *classHints = @[
        @"receipt", @"iap", @"purchase", @"storekit", @"entitle", @"payment", @"paywall"
    ];

    for (int i = 0; i < total; i++) {
        Class cls = list[i];
        if (!cls) continue;
        const char *cn = class_getName(cls);
        if (!cn) continue;
        NSString *cname = [[NSString stringWithUTF8String:cn] lowercaseString];
        if (!cname) continue;

        // ما نلمس أصناف النظام
        if ([cname hasPrefix:@"ns"] || [cname hasPrefix:@"ui"] ||
            [cname hasPrefix:@"ca"] || [cname hasPrefix:@"cf"] ||
            [cname hasPrefix:@"sk"] || [cname hasPrefix:@"__"]) continue;

        BOOL hit = NO;
        for (NSString *h in classHints) if ([cname containsString:h]) { hit = YES; break; }
        if (!hit) continue;

        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        if (!methods) continue;

        for (unsigned int j = 0; j < mcount; j++) {
            Method m = methods[j];
            SEL sel = method_getName(m);
            if (!sel) continue;
            NSString *sname = [NSStringFromSelector(sel) lowercaseString];
            if (!GH_NameHint(sname)) continue;
            if (method_getNumberOfArguments(m) != 2) continue;   // بدون وسائط
            const char *enc = method_getTypeEncoding(m);
            if (!enc || (enc[0] != 'c' && enc[0] != 'B')) continue;
            method_setImplementation(m, (IMP)GH_Yes);
        }
        free(methods);
    }
    free(list);
}

// ── تجاوز كشف الجيلبريك (خفيف) ────────────────────────────
static BOOL (*o_fileExists)(id, SEL, NSString *);
static BOOL n_fileExists(id self, SEL _cmd, NSString *path) {
    if (GH_CfgBool(@"BypassJBDetection", YES) && GH_HasText(path)) {
        static NSArray<NSString *> *bad;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            bad = @[
                @"/Applications/Cydia.app", @"/Library/MobileSubstrate",
                @"/bin/bash", @"/usr/sbin/sshd", @"/etc/apt",
                @"/private/jailbreak.txt", @"/usr/lib/libsubstrate.dylib",
                @"/var/lib/dpkg", @"/var/cache/apt"
            ];
        });
        if ([bad containsObject:path]) return NO;
    }
    return o_fileExists ? o_fileExists(self, _cmd, path) : NO;
}

// ════════════════════════════════════════════════════════════
#pragma mark - 3) خنق رسائل الحقوق / الترحيب
// ════════════════════════════════════════════════════════════

static NSArray<NSString *> *GH_KillWords(void) {
    static NSArray *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *base = [@[
            @"cracked by", @"crack by", @"cracked", @"crack",
            @"mod by", @"modded by", @"modded",
            @"hacked by", @"hacked", @"patched by", @"patched",
            @"unlocked by", @"premium unlocked", @"premium version",
            @"geniushack", @"ffipa", @"t.me/", @"telegram.me/",
            @"نسخة مكركة", @"مكرك", @"تنبيه", @"حقوق",
            @"破解", @"修改", @"免费"
        ] mutableCopy];

        for (id w in GH_CfgArr(@"ExtraKillWords"))
            if ([w isKindOfClass:[NSString class]] && [(NSString *)w length]) [base addObject:w];

        for (id w in GH_CfgArr(@"IgnoreKillWords"))
            if ([w isKindOfClass:[NSString class]]) [base removeObject:w];

        words = [base copy];
    });
    return words;
}

static BOOL GH_IsBadText(id text) {
    if (!GH_HasText(text)) return NO;
    NSString *low = [(NSString *)text lowercaseString];
    for (NSString *w in GH_KillWords())
        if ([low containsString:[w lowercaseString]]) return YES;
    return NO;
}

static void GH_Kill(UIView *v) {
    if (!v || v.tag == GH_OWN) return;
    v.hidden = YES;
    v.alpha = 0.0;
    GH_Safe(^{ [v removeFromSuperview]; });
}

// كنس الشجرة
static void GH_Sweep(UIView *v, int depth) {
    if (!v || depth > 60 || v.tag == GH_OWN) return;

    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (GH_IsBadText(l.text) || GH_IsBadText(l.attributedText.string)) { GH_Kill(v); return; }
    } else if ([v isKindOfClass:[UITextView class]]) {
        UITextView *t = (UITextView *)v;
        if (GH_IsBadText(t.text) || GH_IsBadText(t.attributedText.string)) { GH_Kill(v); return; }
    } else if ([v isKindOfClass:[UITextField class]]) {
        UITextField *f = (UITextField *)v;
        if (GH_IsBadText(f.text) || GH_IsBadText(f.placeholder)) { GH_Kill(v); return; }
    } else if ([v isKindOfClass:[UIButton class]]) {
        if (GH_IsBadText([(UIButton *)v titleForState:UIControlStateNormal])) { GH_Kill(v); return; }
    }

    // الطبقات: CATextLayer يرسم نص بدون UILabel
    GH_Safe(^{
        CALayer *layer = v.layer;
        if (!layer) return;
        for (CALayer *sub in [layer.sublayers copy]) {
            if (![sub isKindOfClass:[CATextLayer class]]) continue;
            CATextLayer *tl = (CATextLayer *)sub;
            id s = (__bridge id)tl.string;
            if ([s isKindOfClass:[NSAttributedString class]]) s = ((NSAttributedString *)s).string;
            if (GH_IsBadText(s)) {
                tl.string = @"";
                tl.hidden = YES;
                [tl removeFromSuperlayer];
            }
        }
    });

    for (UIView *s in [v.subviews copy]) GH_Sweep(s, depth + 1);
}

static void GH_SweepAll(void) {
    if (!GH_CfgBool(@"HideWatermark", YES)) return;
    GH_Safe(^{
        NSMutableArray *windows = [NSMutableArray array];
        if (@available(iOS 13.0, *)) {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if ([sc isKindOfClass:[UIWindowScene class]])
                    [windows addObjectsFromArray:((UIWindowScene *)sc).windows];
            }
        }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [windows addObjectsFromArray:[UIApplication sharedApplication].windows];
#pragma clang diagnostic pop
        for (UIWindow *w in windows) GH_Sweep(w, 0);
    });
}

// ── الهوكات ──────────────────────────────────────────────
static void (*o_setText)(id, SEL, NSString *);
static void n_setText(id self, SEL _cmd, NSString *text) {
    if (GH_CfgBool(@"HideWatermark", YES) && [(UIView *)self tag] != GH_OWN && GH_IsBadText(text)) {
        if (o_setText) o_setText(self, _cmd, @"");
        return;
    }
    if (o_setText) o_setText(self, _cmd, text);
}

static void (*o_setAttrText)(id, SEL, NSAttributedString *);
static void n_setAttrText(id self, SEL _cmd, NSAttributedString *text) {
    if (GH_CfgBool(@"HideWatermark", YES) && [(UIView *)self tag] != GH_OWN && GH_IsBadText(text.string)) {
        if (o_setAttrText) o_setAttrText(self, _cmd, nil);
        return;
    }
    if (o_setAttrText) o_setAttrText(self, _cmd, text);
}

static void (*o_addSubview)(id, SEL, UIView *);
static void n_addSubview(id self, SEL _cmd, UIView *v) {
    if (o_addSubview) o_addSubview(self, _cmd, v);
    if (GH_CfgBool(@"HideWatermark", YES) && v && v.tag != GH_OWN) GH_Sweep(v, 0);
}

static void (*o_insertSubview)(id, SEL, UIView *, NSInteger);
static void n_insertSubview(id self, SEL _cmd, UIView *v, NSInteger idx) {
    if (o_insertSubview) o_insertSubview(self, _cmd, v, idx);
    if (GH_CfgBool(@"HideWatermark", YES) && v && v.tag != GH_OWN) GH_Sweep(v, 0);
}

static void (*o_layerString)(id, SEL, id);
static void n_layerString(id self, SEL _cmd, id str) {
    id s = str;
    if ([s isKindOfClass:[NSAttributedString class]]) s = ((NSAttributedString *)s).string;
    if (GH_CfgBool(@"HideWatermark", YES) && GH_IsBadText(s)) {
        if (o_layerString) o_layerString(self, _cmd, @"");
        return;
    }
    if (o_layerString) o_layerString(self, _cmd, str);
}

static void (*o_drawInRect)(id, SEL, CGRect, NSDictionary *);
static void n_drawInRect(id self, SEL _cmd, CGRect rect, NSDictionary *attrs) {
    if (GH_CfgBool(@"HideWatermark", YES) && GH_IsBadText(self)) return;
    if (o_drawInRect) o_drawInRect(self, _cmd, rect, attrs);
}

static void (*o_drawAtPoint)(id, SEL, CGPoint, NSDictionary *);
static void n_drawAtPoint(id self, SEL _cmd, CGPoint p, NSDictionary *attrs) {
    if (GH_CfgBool(@"HideWatermark", YES) && GH_IsBadText(self)) return;
    if (o_drawAtPoint) o_drawAtPoint(self, _cmd, p, attrs);
}

static id (*o_alert)(id, SEL, NSString *, NSString *, NSInteger);
static id n_alert(id self, SEL _cmd, NSString *title, NSString *msg, NSInteger style) {
    if (GH_CfgBool(@"HideWatermark", YES) && (GH_IsBadText(title) || GH_IsBadText(msg))) {
        return o_alert ? o_alert(self, _cmd, @"", @"", style) : nil;
    }
    return o_alert ? o_alert(self, _cmd, title, msg, style) : nil;
}

static void (*o_setTitle)(id, SEL, NSString *);
static void n_setTitle(id self, SEL _cmd, NSString *t) {
    if (GH_CfgBool(@"HideWatermark", YES) && GH_IsBadText(t)) {
        if (o_setTitle) o_setTitle(self, _cmd, @"");
        return;
    }
    if (o_setTitle) o_setTitle(self, _cmd, t);
}

static void (*o_setBtnTitle)(id, SEL, NSString *, NSUInteger);
static void n_setBtnTitle(id self, SEL _cmd, NSString *t, NSUInteger state) {
    if (GH_CfgBool(@"HideWatermark", YES) && GH_IsBadText(t)) {
        if (o_setBtnTitle) o_setBtnTitle(self, _cmd, @"", state);
        return;
    }
    if (o_setBtnTitle) o_setBtnTitle(self, _cmd, t, state);
}

// ── شاشة ترحيب كاملة → تطرد نفسها ────────────────────────
static NSMutableSet<NSString *> *GH_KilledVCs(void) {
    static NSMutableSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSMutableSet set]; });
    return s;
}

static void (*o_viewDidAppear)(id, SEL, BOOL);
static void n_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (o_viewDidAppear) o_viewDidAppear(self, _cmd, animated);

    if (GH_CfgBool(@"HideWatermark", YES) && GH_CfgBool(@"HideWelcomeScreens", YES)) {
        NSString *low = [[NSStringFromClass([self class]) lowercaseString] copy];
        static NSArray *hints;
        static dispatch_once_t once2;
        dispatch_once(&once2, ^{
            hints = @[@"welcome", @"onboard", @"introview", @"watermark",
                      @"copyright", @"credits", @"splash"];
        });
        BOOL hit = NO;
        for (NSString *h in hints) if ([low containsString:h]) { hit = YES; break; }

        if (hit) {
            NSString *k = [NSString stringWithFormat:@"%p", self];
            if (![GH_KilledVCs() containsObject:k]) {
                [GH_KilledVCs() addObject:k];
                UIViewController *vc = (UIViewController *)self;
                dispatch_async(dispatch_get_main_queue(), ^{
                    GH_Safe(^{
                        if (vc.presentingViewController) [vc dismissViewControllerAnimated:NO completion:nil];
                        else if (vc.navigationController && vc.navigationController.viewControllers.count > 1)
                            [vc.navigationController popViewControllerAnimated:NO];
                    });
                });
            }
        }
    }
    GH_SweepAll();
}

// ════════════════════════════════════════════════════════════
#pragma mark - 4) بصمتك
// ════════════════════════════════════════════════════════════

static UIView *GH_MarkView = nil;

static void GH_ResetMark(void) {
    GH_Safe(^{
        if (GH_MarkView) { [GH_MarkView removeFromSuperview]; GH_MarkView = nil; }
    });
}

static void GH_ShowMark(void) {
    if (!GH_CfgBool(@"ShowMark", YES)) return;

    NSString *text = GH_CfgStr(@"MarkText", @"cracked by\nGeniusHack\n@ffipa");
    double delay   = GH_CfgDouble(@"MarkDelay", 3.0);
    double dur     = GH_CfgDouble(@"MarkDuration", 6.0);
    BOOL persist   = GH_CfgBool(@"PersistentMark", NO);
    BOOL top       = [GH_CfgStr(@"MarkPosition", @"bottom") isEqualToString:@"top"];

    dispatch_block_t build = ^{
        UIWindow *w = GH_KeyWindow();
        if (!w) return;
        if (GH_MarkView && GH_MarkView.superview) return;

        CGSize screen = w.bounds.size;
        CGFloat boxW = 220.0, boxH = 92.0;

        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, boxW, boxH)];
        box.tag = GH_OWN;
        box.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.75];
        box.layer.cornerRadius = 14.0;
        box.layer.masksToBounds = YES;
        box.userInteractionEnabled = YES;
        box.alpha = 0.0;
        box.center = CGPointMake(screen.width / 2.0,
                                 top ? (70.0 + boxH / 2.0)
                                     : (screen.height - 95.0 - boxH / 2.0));
        box.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                               UIViewAutoresizingFlexibleRightMargin |
                               (top ? UIViewAutoresizingFlexibleBottomMargin
                                    : UIViewAutoresizingFlexibleTopMargin);

        UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(box.bounds, 10, 10)];
        label.tag = GH_OWN;          // ← التاق قبل النص
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont boldSystemFontOfSize:13.0];
        label.text = text;

        [box addSubview:label];
        [w addSubview:box];
        GH_MarkView = box;

        [UIView animateWithDuration:0.35 animations:^{ box.alpha = 1.0; }];

        if (!persist && dur > 0) {
            [UIView animateWithDuration:0.6
                                  delay:(NSTimeInterval)dur
                                options:0
                             animations:^{ box.alpha = 0.0; }
                             completion:^(BOOL finished) {
                [box removeFromSuperview];
                if (GH_MarkView == box) GH_MarkView = nil;
            }];
        }
    };

    if (delay > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), build);
    } else {
        dispatch_async(dispatch_get_main_queue(), build);
    }
}

// ════════════════════════════════════════════════════════════
#pragma mark - 5) التركيب
// ════════════════════════════════════════════════════════════

static void GH_InstallHooks(void) {
    if (GH_CfgBool(@"HideWatermark", YES)) {
        Class labelCls = objc_getClass("UILabel");
        Class tvCls    = objc_getClass("UITextView");
        Class tfCls    = objc_getClass("UITextField");
        Class viewCls  = objc_getClass("UIView");
        Class btnCls   = objc_getClass("UIButton");
        Class layerCls = objc_getClass("CATextLayer");
        Class strCls   = objc_getClass("NSString");
        Class navItem  = objc_getClass("UINavigationItem");
        Class vcCls    = objc_getClass("UIViewController");
        Class alertCls = objc_getClass("UIAlertController");

        o_setText     = (void (*)(id, SEL, NSString *))GH_Swz(labelCls, @selector(setText:), (IMP)n_setText);
        o_setAttrText = (void (*)(id, SEL, NSAttributedString *))GH_Swz(labelCls, @selector(setAttributedText:), (IMP)n_setAttrText);

        GH_Swz(tvCls, @selector(setText:), (IMP)n_setText);
        GH_Swz(tfCls, @selector(setText:), (IMP)n_setText);

        o_addSubview    = (void (*)(id, SEL, UIView *))GH_Swz(viewCls, @selector(addSubview:), (IMP)n_addSubview);
        o_insertSubview = (void (*)(id, SEL, UIView *, NSInteger))GH_Swz(viewCls, @selector(insertSubview:atIndex:), (IMP)n_insertSubview);

        o_layerString = (void (*)(id, SEL, id))GH_Swz(layerCls, @selector(setString:), (IMP)n_layerString);

        o_setBtnTitle = (void (*)(id, SEL, NSString *, NSUInteger))GH_Swz(btnCls, @selector(setTitle:forState:), (IMP)n_setBtnTitle);
        o_setTitle    = (void (*)(id, SEL, NSString *))GH_Swz(navItem, @selector(setTitle:), (IMP)n_setTitle);

        o_drawInRect  = (void (*)(id, SEL, CGRect, NSDictionary *))GH_Swz(strCls, @selector(drawInRect:withAttributes:), (IMP)n_drawInRect);
        o_drawAtPoint = (void (*)(id, SEL, CGPoint, NSDictionary *))GH_Swz(strCls, @selector(drawAtPoint:withAttributes:), (IMP)n_drawAtPoint);

        o_alert = (id (*)(id, SEL, NSString *, NSString *, NSInteger))
                  GH_SwzCls(alertCls, @selector(alertControllerWithTitle:message:preferredStyle:), (IMP)n_alert);

        o_viewDidAppear = (void (*)(id, SEL, BOOL))GH_Swz(vcCls, @selector(viewDidAppear:), (IMP)n_viewDidAppear);

        NSTimer *timer = [NSTimer timerWithTimeInterval:0.25
                                                repeats:YES
                                                  block:^(NSTimer *t) { GH_SweepAll(); }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    }

    if (GH_CfgBool(@"Crack", YES)) {
        Class udCls = objc_getClass("NSUserDefaults");
        o_udBool = (BOOL (*)(id, SEL, NSString *))GH_Swz(udCls, @selector(boolForKey:), (IMP)n_udBool);
        o_udObj  = (id (*)(id, SEL, NSString *))GH_Swz(udCls, @selector(objectForKey:), (IMP)n_udObj);

        Class queueCls = objc_getClass("SKPaymentQueue");
        o_addPayment = (void (*)(id, SEL, id))GH_Swz(queueCls, @selector(addPayment:), (IMP)n_addPayment);
        o_restore    = (void (*)(id, SEL))GH_Swz(queueCls, @selector(restoreCompletedTransactions), (IMP)n_restore);
        o_finishTxn  = (void (*)(id, SEL, id))GH_Swz(queueCls, @selector(finishTransaction:), (IMP)n_finishTxn);

        Class txnCls = objc_getClass("SKPaymentTransaction");
        if (txnCls) {
            GH_Swz(txnCls, @selector(transactionState), (IMP)GH_TxnPurchased);
            GH_Swz(txnCls, @selector(error), (IMP)GH_Nil);
        }

        GH_HookReceiptChecks();
        GH_PrimeDefaults();

        Class fmCls = objc_getClass("NSFileManager");
        o_fileExists = (BOOL (*)(id, SEL, NSString *))GH_Swz(fmCls, @selector(fileExistsAtPath:), (IMP)n_fileExists);
    }
}

__attribute__((constructor))
static void GH_Init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        GH_Safe(^{ GH_InstallHooks(); });

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            GH_SweepAll();
            if (GH_CfgBool(@"ShowMark", YES)) {
                GH_ResetMark();
                GH_ShowMark();
            }
        }];

        GH_SweepAll();
        GH_ShowMark();
    });
}
