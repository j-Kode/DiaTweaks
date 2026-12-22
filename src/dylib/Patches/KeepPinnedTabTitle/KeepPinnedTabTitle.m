#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

extern DPPatch DPKeepPinnedTabTitle;
static char DPDiaTitleKey;
static BOOL DPSettingPinnedTitle;

// A Swift struct's fields are only readable from its description: customTitle: Optional("Work").
static NSString *DPOptionalText(NSString *text, NSString *field) {
    NSRange start = [text rangeOfString:[field stringByAppendingString:@": Optional(\""]];
    if (start.location == NSNotFound) return nil;
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = NSMaxRange(start); i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '"') return out.length ? out : nil;
        if (c == '\\' && i + 1 < text.length) {
            c = [text characterAtIndex:++i];
            if (c == 'u' && i + 1 < text.length && [text characterAtIndex:i + 1] == '{') {
                NSRange close = [text rangeOfString:@"}" options:0 range:NSMakeRange(i, text.length - i)];
                if (close.location == NSNotFound) return nil;
                unsigned scalar = 0;
                [[NSScanner scannerWithString:[text substringWithRange:NSMakeRange(i + 2, close.location - i - 2)]] scanHexInt:&scalar];
                uint32_t little = CFSwapInt32HostToLittle(scalar);
                NSString *piece = [[NSString alloc] initWithBytes:&little length:4 encoding:NSUTF32LittleEndianStringEncoding];
                if (piece) [out appendString:piece];
                i = close.location;
                continue;
            }
            c = c == 'n' ? '\n' : c == 't' ? '\t' : c == 'r' ? '\r' : c;
        }
        [out appendFormat:@"%C", c];
    }
    return nil;
}

// The name the user gave a pinned tab, which Dia keeps in `stored` but only shows while the tab has no page open.
static NSString *DPPinnedCustomTitle(NSView *content) {
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    if (!pinned || !*pinned) return nil;
    id stored = DPSwiftValue(attributes, @"stored");
    id direct = DPSwiftValue(stored, @"customTitle");
    if ([direct isKindOfClass:NSString.class]) return [direct length] ? direct : nil;
    return DPOptionalText([stored description], @"customTitle");
}

static NSView *DPPinnedTitleView(NSView *content) {
    Ivar ivar = class_getInstanceVariable(object_getClass(content), "$__lazy_storage_$_titleView");
    id view = ivar ? object_getIvar(content, ivar) : nil;
    return [view isKindOfClass:NSView.class] ? view : nil;
}

static NSView *DPTitleContent(NSView *label) {
    NSView *content = label.superview;
    while (content && !DPIsKind(content, DPDiaTabContentView)) content = content.superview;
    NSView *title = content ? DPPinnedTitleView(content) : nil;
    return title && (label == title || [label isDescendantOf:title]) ? content : nil;
}

static void DPCollectTitleLabels(NSView *view, Class cls, NSMutableArray<NSTextField *> *out) {
    if ([view isKindOfClass:cls] && [view isKindOfClass:NSTextField.class]) [out addObject:(NSTextField *)view];
    for (NSView *sub in view.subviews) DPCollectTitleLabels(sub, cls, out);
}

static NSArray<NSTextField *> *DPTitleLabels(NSView *content) {
    NSMutableArray<NSTextField *> *labels = [NSMutableArray array];
    Class cls = objc_getClass(DPDiaFeatheredLabel);
    NSView *title = DPPinnedTitleView(content);
    if (cls && title) DPCollectTitleLabels(title, cls, labels);
    return labels;
}

static void DPTitleLabel_setStringValue(NSTextField *self, SEL _cmd, NSString *value) {
    if (DPSettingPinnedTitle || (!DPKeepPinnedTabTitle.on && !DPGet(self, &DPDiaTitleKey)))
        return DPCallOriginal(DPTitleLabel_setStringValue, self, value);
    NSView *content = DPKeepPinnedTabTitle.on && value ? DPTitleContent(self) : nil;
    NSString *custom = content ? DPPinnedCustomTitle(content) : nil;
    if (custom && ![custom isEqualToString:value]) DPOverride(self, &DPDiaTitleKey, value, custom);
    else if (DPGet(self, &DPDiaTitleKey)) DPSet(self, &DPDiaTitleKey, nil);
    DPCallOriginal(DPTitleLabel_setStringValue, self, custom ?: value);
}

// Renaming an open tab, or switching the tweak, changes what to show without Dia setting the title again.
static void DPSyncPinnedTitle(NSView *content) {
    NSString *custom = DPKeepPinnedTabTitle.on ? DPPinnedCustomTitle(content) : nil;
    for (NSTextField *label in DPTitleLabels(content)) {
        if (!custom && !DPGet(label, &DPDiaTitleKey)) continue;
        NSString *dia = DPDiaValue(label, &DPDiaTitleKey, label.stringValue), *want = custom ?: dia;
        if (custom && dia && ![custom isEqualToString:dia]) DPOverride(label, &DPDiaTitleKey, dia, custom);
        else DPSet(label, &DPDiaTitleKey, nil);
        if (!want || [label.stringValue isEqualToString:want]) continue;
        DPSettingPinnedTitle = YES;
        label.stringValue = want;
        DPSettingPinnedTitle = NO;
        label.needsLayout = YES;
        label.superview.needsLayout = YES;
    }
}

static void DPTitleContent_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPTitleContent_layout, self);
    DPSyncPinnedTitle(self);
}

static void DPApplyKeepPinnedTabTitle(DPPatch *patch) {
    DPRelayoutTabContents();
    for (NSView *content in DPFindViews(DPDiaTabContentView)) DPSyncPinnedTitle(content);
}

static NSString *DPVerifyKeepPinnedTabTitle(DPPatch *patch) {
    for (NSView *content in DPFindViews(DPDiaTabContentView)) {
        if (content.needsLayout) continue;
        __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
        BOOL *pinned = DPPinnedIvar(attributes);
        if (!pinned || !*pinned) continue;
        if (!DPIvar(attributes, "stored") || !DPSwiftValue(attributes, @"stored")) return @"can’t read a pinned tab’s custom title";
        NSString *custom = DPPinnedCustomTitle(content);
        for (NSTextField *label in DPTitleLabels(content)) {
            if (patch->on && custom && DPIsOpenPinned(content) && ![label.stringValue isEqualToString:custom])
                return @"open pinned tab shows the page’s title";
            if (!patch->on && DPGet(label, &DPDiaTitleKey)) return @"pinned tab keeps its custom title override";
        }
    }
    return nil;
}

static void DPInstallKeepPinnedTabTitle(void) {
    DPHook(DPDiaFeatheredLabel, @selector(setStringValue:), (IMP)DPTitleLabel_setStringValue);
    DPHook(DPDiaTabContentView, @selector(layout), (IMP)DPTitleContent_layout);
}

DP_PATCH(DPKeepPinnedTabTitle) {
    .key = @"keepPinnedTabTitle",
    .order = 84,
    .section = @"Sidebar & Tab Bar",
    .group = @"pinnedTabs",
    .title = @"Keep Custom Titles on Pinned Tabs",
    .detail = @"Keep showing the name you gave a pinned tab while it has a page open, instead of the page’s own title, as in Arc.",
    .symbol = @"pencil.line pencil",
    .tint = @"systemTealColor",
    .classes = DPClasses(DPDiaTabContentView, DPDiaTabPageAttributes, DPDiaFeatheredLabel),
    .install = DPInstallKeepPinnedTabTitle,
    .apply = DPApplyKeepPinnedTabTitle,
    .verify = DPVerifyKeepPinnedTabTitle,
};
