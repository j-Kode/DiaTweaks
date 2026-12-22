#import "StdPatch/StdPatch.h"

extern DPPatch DPProfileEmoji, DPProfileEmojiCurrentOnly, DPProfileEmojiLarge;

static NSString *const DPEmojisKey = @"profileEmojis";
static const CGFloat DPSidebarEmojiSize = 13.5, DPSidebarEmojiWidth = 16, DPSidebarDotWidth = 6, DPSidebarGap = 10;
static NSHashTable<NSViewController *> *DPProfilePanes;
static char DPLabelKey, DPRowKey, DPNativeFrameKey, DPDotShiftedKey, DPSwitcherKey;

// Larger Icons and Click Area: a bigger emoji, and more room around each item so there is more of it to click.
static BOOL DPLargeItems(void) { return DPProfileEmoji.on && DPProfileEmojiLarge.on; }
static CGFloat DPItemEmojiSize(void) { return DPLargeItems() ? 15 : DPSidebarEmojiSize; }
static CGFloat DPItemEmojiWidth(void) { return DPLargeItems() ? 22 : DPSidebarEmojiWidth; }
static CGFloat DPItemGap(void) { return DPLargeItems() ? 16 : DPSidebarGap; }

// A shade behind each profile showing where a click chooses it, darker under the pointer. Clicks pass through to the item.
@interface DPProfileHoverView : NSView
@property(nonatomic) BOOL hovered;
@end

@implementation DPProfileHoverView {
    NSTrackingArea *_area;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)updateLayer {
    self.layer.cornerRadius = 7;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:self.hovered ? 0.16 : 0.07].CGColor;
}
- (void)setHovered:(BOOL)hovered {
    if (_hovered == hovered) return;
    _hovered = hovered;
    self.needsDisplay = YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area) [self removeTrackingArea:_area];
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                           owner:self userInfo:nil];
    [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; }
@end

static char DPHoverAreaKey;

// The shades sit in the switcher under its items, so they can be as tall as the row a click is taken from.
static void DPSyncHoverAreas(NSView *switcher, NSArray<NSView *> *items, BOOL show) {
    NSMutableSet<NSView *> *kept = [NSMutableSet set];
    CGFloat height = MIN(NSHeight(switcher.bounds), 28);
    for (NSView *item in show ? items : @[]) {
        if (item.superview != switcher || item.hidden || NSWidth(item.frame) < 8 || height < 8) continue;
        DPProfileHoverView *shade = DPGet(item, &DPHoverAreaKey);
        if (!shade) {
            shade = [DPProfileHoverView new];
            shade.wantsLayer = YES;
            DPSet(item, &DPHoverAreaKey, shade);
        }
        if (shade.superview != switcher) [switcher addSubview:shade positioned:NSWindowBelow relativeTo:nil];
        NSRect target = NSMakeRect(NSMinX(item.frame) + 2, round(NSMidY(switcher.bounds) - height / 2), NSWidth(item.frame) - 4, height);
        if (!NSEqualRects(shade.frame, target)) shade.frame = target;
        [kept addObject:shade];
    }
    for (NSView *sub in [switcher.subviews copy])
        if ([sub isKindOfClass:DPProfileHoverView.class] && ![kept containsObject:sub]) [sub removeFromSuperview];
    if (!show) for (NSView *item in items) if (DPGet(item, &DPHoverAreaKey)) DPSet(item, &DPHoverAreaKey, nil);
}

// A selection Dia no longer exposes counts as current, so a renamed property can't hide every emoji.
static BOOL DPCurrent(id selection) {
    return !DPProfileEmojiCurrentOnly.on || !selection || [selection boolValue];
}

// Every item lays out and redraws often, so the saved emojis are read once and dropped when settings change.
static NSDictionary *DPEmojiCache;
static BOOL DPEmojiCached;
static os_unfair_lock DPEmojiLock = OS_UNFAIR_LOCK_INIT;

static NSDictionary *DPSavedEmojis(void) {
    os_unfair_lock_lock(&DPEmojiLock);
    if (!DPEmojiCached) {
        DPEmojiCache = [DPSettingsDefaults() dictionaryForKey:DPEmojisKey];
        DPEmojiCached = YES;
    }
    NSDictionary *emojis = DPEmojiCache;
    os_unfair_lock_unlock(&DPEmojiLock);
    return emojis;
}

static void DPForgetEmojis(void) {
    os_unfair_lock_lock(&DPEmojiLock);
    DPEmojiCache = nil;
    DPEmojiCached = NO;
    os_unfair_lock_unlock(&DPEmojiLock);
}

static NSString *DPEmoji(NSString *spaceID, BOOL current) {
    if (!DPProfileEmoji.on || !spaceID || !current) return nil;
    return DPSavedEmojis()[spaceID];
}

static NSString *DPSpaceIDOf(NSView *view, NSDictionary *views) {
    for (id key in views) if (views[key] == view) return [key description];
    return nil;
}

static BOOL DPAnyEmoji(NSDictionary *views, NSDictionary *emojis) {
    for (id key in views)
        if (emojis[[key description]] && DPCurrent(DPSwiftValue(views[key], @"isSelected"))) return YES;
    return NO;
}

static void DPShowEmoji(NSView *host, NSView *dot, NSString *emoji, CGFloat size, CGFloat alpha) {
    NSTextField *label = DPGet(host, &DPLabelKey);
    if (!emoji) {
        if (!label) return;
        if (dot.hidden) dot.hidden = NO;
        [label removeFromSuperview];
        DPSet(host, &DPLabelKey, nil);
        return;
    }
    if (!dot.hidden) dot.hidden = YES;
    BOOL resized = !label;
    if (!label) {
        label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = YES;
        label.alignment = NSTextAlignmentCenter;
        [host addSubview:label];
        DPSet(host, &DPLabelKey, label);
    }
    if (![label.stringValue isEqual:emoji]) {
        label.stringValue = emoji;
        resized = YES;
    }
    if (fabs(label.font.pointSize - size) > 0.01) {
        label.font = [NSFont systemFontOfSize:size];
        resized = YES;
    }
    if (fabs(label.alphaValue - alpha) > 0.001) label.alphaValue = alpha;
    NSSize fit = (resized || NSWidth(label.frame) <= 0 || NSHeight(label.frame) <= 0)
        ? [label sizeThatFits:NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX)]
        : label.frame.size;
    if (fit.width <= 0 || fit.height <= 0) {
        [label sizeToFit];
        fit = label.frame.size;
    }
    NSRect target = (NSRect){ { round(NSMidX(host.bounds) - fit.width / 2), round(NSMidY(host.bounds) - fit.height / 2) }, fit };
    if (!NSEqualRects(label.frame, target)) label.frame = target;
}

static void DPShowSidebarItem(NSView *item) {
    NSTextField *existing = DPGet(item, &DPLabelKey);
    BOOL shifted = [DPGet(item, &DPDotShiftedKey) boolValue];
    if (!DPProfileEmoji.on && !existing && !shifted) return;
    NSDictionary *views = DPSwiftValue(item.superview, @"itemViews");
    NSDictionary *emojis = DPProfileEmoji.on ? DPSavedEmojis() : nil;
    id selection = DPSwiftValue(item, @"isSelected");
    BOOL selected = [selection boolValue];
    NSString *emoji = DPEmoji(DPSpaceIDOf(item, views), DPCurrent(selection));
    BOOL any = emoji != nil || (emojis.count && DPAnyEmoji(views, emojis));
    if (!existing && !any && !shifted) return;
    NSView *dot = DPSwiftValue(item, @"$__lazy_storage_$_dotView");
    if (!emoji) {
        if (dot) {
            NSPoint origin = NSMakePoint(round(NSMidX(item.bounds) - NSWidth(dot.frame) / 2), NSMinY(dot.frame));
            if (!NSEqualPoints(dot.frame.origin, origin)) [dot setFrameOrigin:origin];
        }
        BOOL shift = dot && any;
        if (shift != shifted) DPSet(item, &DPDotShiftedKey, shift ? @YES : nil);
    }
    DPShowEmoji(item, dot, emoji, DPItemEmojiSize(), selected ? 1 : 0.45);
}

static CGFloat DPSidebarItemWidth(NSView *item, NSDictionary *views, NSDictionary *emojis) {
    NSString *spaceID = DPSpaceIDOf(item, views);
    BOOL showEmoji = spaceID && emojis[spaceID] && DPCurrent(DPSwiftValue(item, @"isSelected"));
    return (showEmoji ? DPItemEmojiWidth() : DPSidebarDotWidth) + DPItemGap();
}

static NSComparisonResult DPSidebarCompareItems(NSView *a, NSView *b) {
    NSValue *va = DPGet(a, &DPNativeFrameKey), *vb = DPGet(b, &DPNativeFrameKey);
    CGFloat left = va ? NSMidX(va.rectValue) : NSMidX(a.frame);
    CGFloat right = vb ? NSMidX(vb.rectValue) : NSMidX(b.frame);
    if (left < right) return NSOrderedAscending;
    return left > right ? NSOrderedDescending : NSOrderedSame;
}

static void DPLayoutSidebarRow(NSView *switcher) {
    BOOL on = DPProfileEmoji.on;
    if (!switcher || (!on && !DPGet(switcher, &DPSwitcherKey))) return;
    if (on && !DPGet(switcher, &DPSwitcherKey)) DPSet(switcher, &DPSwitcherKey, @YES);
    NSDictionary *views = DPSwiftValue(switcher, @"itemViews");
    NSDictionary *emojis = on ? DPSavedEmojis() : nil;
    BOOL adjusted = NO;
    if (!emojis.count || !DPAnyEmoji(views, emojis)) {
        for (NSView *item in views.allValues) {
            NSValue *native = DPGet(item, &DPNativeFrameKey);
            if (!native) continue;
            NSRect target = native.rectValue;
            if (NSWidth(item.frame) >= DPSidebarDotWidth + DPSidebarGap && !NSEqualRects(item.frame, target)) {
                if (!adjusted && !DPMayAdjust(switcher)) return;
                adjusted = YES;
                item.frame = target;
            }
            if (!on) DPSet(item, &DPNativeFrameKey, nil);
        }
        DPSyncHoverAreas(switcher, views.allValues, NO);
        if (!on) DPSet(switcher, &DPSwitcherKey, nil);
        return;
    }
    NSMutableArray<NSView *> *row = [NSMutableArray arrayWithArray:views.allValues];
    [row sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) { return DPSidebarCompareItems(a, b); }];
    CGFloat total = 0;
    for (NSView *item in row) total += DPSidebarItemWidth(item, views, emojis);
    CGFloat x = round(NSMidX(switcher.bounds) - total / 2);
    for (NSView *item in row) {
        CGFloat width = DPSidebarItemWidth(item, views, emojis);
        NSRect target = NSMakeRect(x, NSMinY(item.frame), width, NSHeight(item.frame));
        if (!NSEqualRects(item.frame, target)) {
            if (!adjusted && !DPMayAdjust(switcher)) return;
            adjusted = YES;
            item.frame = target;
        }
        x += width;
    }
    DPSyncHoverAreas(switcher, row, DPLargeItems());
}

static void DPSidebarSwitcher_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSidebarSwitcher_layout, self);
    DPLayoutSidebarRow(self);
}

// The row is taller than its items, so a click just above or below one still chooses it.
static NSView *DPSidebarSwitcher_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    NSView *hit = DPCallOriginal(DPSidebarSwitcher_hitTest, self, point);
    if (hit != self || !DPLargeItems()) return hit;
    NSPoint local = [self convertPoint:point fromView:self.superview];
    NSDictionary *views = DPSwiftValue(self, @"itemViews");
    for (NSView *item in views.allValues) {
        if (![item isKindOfClass:NSView.class] || item.hidden || local.x < NSMinX(item.frame) || local.x >= NSMaxX(item.frame)) continue;
        return [item hitTest:NSMakePoint(NSMidX(item.frame), NSMidY(item.frame))] ?: hit;
    }
    return hit;
}

static void DPSidebarItem_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSView *switcher = self.superview;
    BOOL native = NSWidth(frame) > 0 && NSWidth(frame) < DPSidebarDotWidth + DPSidebarGap, on = DPProfileEmoji.on;
    if (native && switcher && (on || DPGet(switcher, &DPSwitcherKey))) DPSet(self, &DPNativeFrameKey, [NSValue valueWithRect:frame]);
    DPCallOriginal(DPSidebarItem_setFrame, self, frame);
    if (native && on) DPLayoutSidebarRow(switcher);
}

static void DPSidebarItem_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSidebarItem_layout, self);
    DPShowSidebarItem(self);
}

static void DPUpdateEmojiLayer(NSView *view, BOOL selected, NSString *emoji, BOOL relayoutParent) {
    NSTextField *label = DPGet(view, &DPLabelKey);
    if ((emoji != nil) != (label != nil)) {
        __weak NSView *weakSelf = view;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSView *item = weakSelf;
            if (!DPProfileEmoji.on && !DPGet(item, &DPLabelKey)) return;
            if (relayoutParent) item.superview.needsLayout = YES;
            item.needsLayout = YES;
        });
        return;
    }
    if (!label) return;
    CGFloat alpha = selected ? 1 : 0.45;
    if (fabs(label.alphaValue - alpha) > 0.001) label.alphaValue = alpha;
}

static void DPSidebarItem_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSidebarItem_updateLayer, self);
    if (!DPProfileEmoji.on && !DPGet(self, &DPLabelKey)) return;
    id selection = DPSwiftValue(self, @"isSelected");
    NSString *emoji = DPEmoji(DPSpaceIDOf(self, DPSwiftValue(self.superview, @"itemViews")), DPCurrent(selection));
    DPUpdateEmojiLayer(self, [selection boolValue], emoji, YES);
}

static id DPTopDotSelection(NSView *dot, NSString *spaceID) {
    id focusedID = DPSwiftValue(dot.superview, @"focusedSpaceID");
    return focusedID ? @([[focusedID description] isEqual:spaceID]) : DPSwiftValue(dot, @"isSelected");
}

static void DPTopDot_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPTopDot_layout, self);
    NSView *label = DPGet(self, &DPLabelKey);
    if (!DPProfileEmoji.on && !label) return;
    NSView *indicator = self.superview, *dot = nil;
    for (NSView *sub in self.subviews) if (sub != label) { dot = sub; break; }
    NSString *spaceID = DPSpaceIDOf(self, DPSwiftValue(indicator, @"dotViews"));
    id selection = DPTopDotSelection(self, spaceID);
    DPShowEmoji(self, dot, DPEmoji(spaceID, DPCurrent(selection)), 8, [selection boolValue] ? 1 : 0.45);
}

static void DPTopDot_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(DPTopDot_updateLayer, self);
    if (!DPProfileEmoji.on && !DPGet(self, &DPLabelKey)) return;
    NSString *spaceID = DPSpaceIDOf(self, DPSwiftValue(self.superview, @"dotViews"));
    id selection = DPTopDotSelection(self, spaceID);
    DPUpdateEmojiLayer(self, [selection boolValue], DPEmoji(spaceID, DPCurrent(selection)), NO);
}

static void DPRefresh(void) {
    for (const char *const *name = DPClasses(DPDiaSpaceSwitcher, DPDiaSpaceSwitcherItem, DPDiaPageIndicatorDot); *name; name++)
        for (NSView *view in DPFindAllViews(*name)) view.needsLayout = YES;
}

@interface DPEmojiField : NSTextField <NSTextFieldDelegate>
@property(copy) NSString *spaceID;
@end

@implementation DPEmojiField
- (BOOL)becomeFirstResponder {
    BOOL became = [super becomeFirstResponder];
    if (became) dispatch_async(dispatch_get_main_queue(), ^{ [NSApp orderFrontCharacterPalette:self]; });
    return became;
}

- (void)controlTextDidChange:(NSNotification *)note {
    __block NSString *last = @"";
    [self.stringValue enumerateSubstringsInRange:NSMakeRange(0, self.stringValue.length) options:NSStringEnumerationByComposedCharacterSequences
                                      usingBlock:^(NSString *character, NSRange _, NSRange __, BOOL *___) { last = character; }];
    last = [last stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![self.stringValue isEqual:last]) self.stringValue = last;
    NSMutableDictionary *emoji = [[DPSettingsDefaults() dictionaryForKey:DPEmojisKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    emoji[self.spaceID] = last.length ? last : nil;
    [DPSettingsDefaults() setObject:emoji forKey:DPEmojisKey];
    DPForgetEmojis();
    DPRefresh();
}
@end

static void DPAddEmojiRow(NSViewController *pane) {
    NSView *group = DPFindView(pane.view, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSettingsFormGroup); });
    NSStackView *rows = (NSStackView *)DPSubview(group, "NSStackView");
    NSTextField *title = (NSTextField *)DPFindView(rows.arrangedSubviews.firstObject, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextField.class]; });
    NSString *spaceID = [DPSwiftValue(pane, @"spaceID") description];
    if (!rows || !title || !spaceID || DPGet(pane, &DPRowKey)) return;

    NSTextField *label = [NSTextField labelWithString:@"Emoji"];
    label.font = title.font;
    label.textColor = title.textColor;
    DPEmojiField *field = [DPEmojiField textFieldWithString:[DPSettingsDefaults() dictionaryForKey:DPEmojisKey][spaceID] ?: @""];
    field.spaceID = spaceID;
    field.delegate = field;
    field.alignment = NSTextAlignmentCenter;
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.placeholderString = @"None";
    NSView *row = [NSView new];
    for (NSView *view in @[ label, field ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:view];
    }
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    [rows addArrangedSubview:line];
    [rows addArrangedSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:42], [row.widthAnchor constraintEqualToAnchor:rows.widthAnchor],
        [line.widthAnchor constraintEqualToAnchor:rows.widthAnchor],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor], [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [field.trailingAnchor constraintEqualToAnchor:row.trailingAnchor], [field.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [field.widthAnchor constraintEqualToConstant:64],
    ]];
    DPSet(pane, &DPRowKey, @[ line, row ]);
}

static void DPRemoveEmojiRow(NSViewController *pane) {
    for (NSView *view in DPGet(pane, &DPRowKey)) [view removeFromSuperview];
    DPSet(pane, &DPRowKey, nil);
}

static void DPApplyProfileEmoji(DPPatch *patch) {
    for (NSViewController *pane in DPProfilePanes.allObjects) {
        if (patch->on) DPAddEmojiRow(pane);
        else DPRemoveEmojiRow(pane);
    }
    DPRefresh();
}

static void DPApplyProfileEmojiCurrentOnly(DPPatch *patch) { DPRefresh(); }
static void DPApplyProfileEmojiLarge(DPPatch *patch) { DPRefresh(); }

static void DPProfilePane_viewDidLoad(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPProfilePane_viewDidLoad, self);
    [DPProfilePanes addObject:self];
    if (DPProfileEmoji.on) DPAddEmojiRow(self);
}

static void DPInstallProfileEmoji(void) {
    DPProfilePanes = [NSHashTable weakObjectsHashTable];
    // The settings signal reapplies saved settings and posts DPPatchesDidChangeNotification; a write from another process posts the defaults one.
    for (NSNotificationName name in @[ DPPatchesDidChangeNotification, NSUserDefaultsDidChangeNotification ])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { DPForgetEmojis(); }];
    DPHookClass(objc_getClass(DPDiaSpaceSwitcher), @selector(layout), (IMP)DPSidebarSwitcher_layout);
    DPHookClass(objc_getClass(DPDiaSpaceSwitcher), @selector(hitTest:), (IMP)DPSidebarSwitcher_hitTest);
    DPHookClass(objc_getClass(DPDiaSpaceSwitcherItem), @selector(setFrame:), (IMP)DPSidebarItem_setFrame);
    DPHook(DPDiaSpaceSwitcherItem, @selector(layout), (IMP)DPSidebarItem_layout);
    DPHook(DPDiaSpaceSwitcherItem, @selector(updateLayer), (IMP)DPSidebarItem_updateLayer);
    DPHook(DPDiaPageIndicatorDot, @selector(layout), (IMP)DPTopDot_layout);
    DPHook(DPDiaPageIndicatorDot, @selector(updateLayer), (IMP)DPTopDot_updateLayer);
    DPHook(DPDiaProfilePane, @selector(viewDidLoad), (IMP)DPProfilePane_viewDidLoad);
}

DP_PATCH(DPProfileEmoji) {
    .key = @"profileEmoji",
    .order = 84,
    .title = @"Profile Emoji",
    .detail = @"Show an emoji in place of each profile’s dot in the profile switcher. Choose them in Settings › Profiles.",
    .symbol = @"emoji.face.grinning.inverse face.smiling.inverse",
    .tint = @"systemRedColor",
    .section = @"Profiles",
    .classes = DPClasses(DPDiaSpaceSwitcher, DPDiaSpaceSwitcherItem, DPDiaPageIndicatorDot, DPDiaProfilePane, DPDiaSettingsFormGroup),
    .install = DPInstallProfileEmoji,
    .apply = DPApplyProfileEmoji,
};

DP_PATCH(DPProfileEmojiCurrentOnly) {
    .key = @"profileEmojiCurrentOnly",
    .order = 84,
    .defaultOn = NO,
    .title = @"Only on Current Profile",
    .detail = @"Show the emoji only for the active profile, keeping the other profiles as dots.",
    .symbol = @"person.crop.circle.fill",
    .tint = @"systemRedColor",
    .requires = @"profileEmoji",
    .apply = DPApplyProfileEmojiCurrentOnly,
};

DP_PATCH(DPProfileEmojiLarge) {
    .key = @"profileEmojiLarge",
    .order = 84,
    .defaultOn = NO,
    .title = @"Larger Icons and Click Area",
    .detail = @"Make each profile’s emoji bigger and give every profile in the switcher more room, with a shade behind each that darkens under the pointer to show where to click, as in Arc.",
    .symbol = @"arrow.up.left.and.arrow.down.right",
    .tint = @"systemRedColor",
    .requires = @"profileEmoji",
    .apply = DPApplyProfileEmojiLarge,
};
