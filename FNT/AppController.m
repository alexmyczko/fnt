/* AppController - main window of FNT.app, a GNUstep front-end for fnt(1),
   "APT, but only for fonts". Every operation is performed by running the
   fnt script itself; the GUI parses its output. */
#import "AppController.h"
#import "FNTRunner.h"
#include <unistd.h>

static NSString *AllFontsRow = @"All installed fonts";
static NSString *UnmanagedRow = @"NOT-MANAGED-BY-FNT";

/* Keys of the per-job context dictionary. */
static NSString *JobSel = @"sel";
static NSString *JobCtx = @"ctx";
static NSString *JobLog = @"log";
static NSString *JobMut = @"mut";

/* ------------------------------------------------------------------ */
/* View helpers                                                        */

static NSTextField *makeLabel(NSString *text, NSRect frame)
{
  NSTextField *f = [[[NSTextField alloc] initWithFrame: frame] autorelease];
  [f setStringValue: text];
  [f setEditable: NO];
  [f setSelectable: NO];
  [f setBezeled: NO];
  [f setBordered: NO];
  [f setDrawsBackground: NO];
  if ([[f cell] cellSize].width > frame.size.width)
    {
      frame.size.width = ceil([[f cell] cellSize].width);
      [f setFrame: frame];
    }
  return f;
}

static NSButton *makeButton(NSString *title, NSRect frame, id target, SEL a)
{
  NSButton *b = [[[NSButton alloc] initWithFrame: frame] autorelease];
  [b setTitle: title];
  [b setButtonType: NSMomentaryPushInButton];
  [b setBezelStyle: NSRoundedBezelStyle];
  [b setTarget: target];
  [b setAction: a];
  if ([[b cell] cellSize].width > frame.size.width)
    {
      frame.size.width = ceil([[b cell] cellSize].width) + 8;
      [b setFrame: frame];
    }
  return b;
}

/* Lays out buttons left to right starting at x, returns next x. */
static CGFloat placeButton(NSView *parent, NSButton *b, CGFloat x, CGFloat y,
                           unsigned int mask)
{
  NSRect f = [b frame];
  f.origin.x = x;
  f.origin.y = y;
  [b setFrame: f];
  [b setAutoresizingMask: mask];
  [parent addSubview: b];
  return x + f.size.width + 6;
}

/* columns: array of { id, title, width } triples flattened */
static NSTableView *makeTable(NSView *parent, NSRect frame, NSArray *cols,
                              id owner)
{
  NSScrollView *sv = [[[NSScrollView alloc] initWithFrame: frame]
                       autorelease];
  NSTableView *tv;
  NSUInteger i;

  [sv setHasVerticalScroller: YES];
  [sv setHasHorizontalScroller: NO];
  [sv setBorderType: NSBezelBorder];
  [sv setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  tv = [[[NSTableView alloc] initWithFrame:
          NSMakeRect(0, 0, frame.size.width, frame.size.height)]
         autorelease];
  for (i = 0; i + 2 < [cols count]; i += 3)
    {
      NSString *ident = [cols objectAtIndex: i];
      NSTableColumn *c = [[[NSTableColumn alloc] initWithIdentifier: ident]
                           autorelease];
      [[c headerCell] setStringValue: [cols objectAtIndex: i + 1]];
      [c setWidth: [[cols objectAtIndex: i + 2] floatValue]];
      [c setEditable: NO];
      [c setResizable: YES];
      [c setSortDescriptorPrototype:
           [[[NSSortDescriptor alloc] initWithKey: ident ascending: YES]
             autorelease]];
      [tv addTableColumn: c];
    }
  [tv setAllowsMultipleSelection: NO];
  [tv setAllowsEmptySelection: YES];
  [tv setAutoresizesAllColumnsToFit: YES];
  [tv setDataSource: owner];
  [tv setDelegate: owner];
  [tv setTarget: owner];
  [sv setDocumentView: tv];
  [parent addSubview: sv];
  return tv;
}

static NSTextView *makeTextView(NSView *parent, NSRect frame, BOOL mono)
{
  NSScrollView *sv = [[[NSScrollView alloc] initWithFrame: frame]
                       autorelease];
  NSSize cs;
  NSTextView *tv;

  [sv setHasVerticalScroller: YES];
  [sv setHasHorizontalScroller: NO];
  [sv setBorderType: NSBezelBorder];
  [sv setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  cs = [sv contentSize];
  tv = [[[NSTextView alloc] initWithFrame:
          NSMakeRect(0, 0, cs.width, cs.height)] autorelease];
  [tv setMinSize: NSMakeSize(0, cs.height)];
  [tv setMaxSize: NSMakeSize(1e7, 1e7)];
  [tv setVerticallyResizable: YES];
  [tv setHorizontallyResizable: NO];
  [tv setAutoresizingMask: NSViewWidthSizable];
  [[tv textContainer] setContainerSize: NSMakeSize(cs.width, 1e7)];
  [[tv textContainer] setWidthTracksTextView: YES];
  [tv setEditable: NO];
  [tv setSelectable: YES];
  [tv setRichText: !mono];
  if (mono)
    [tv setFont: [NSFont userFixedPitchFontOfSize: 11]];
  [sv setDocumentView: tv];
  [parent addSubview: sv];
  return tv;
}

static NSMenuItem *addItem(NSMenu *menu, NSString *title, SEL action,
                           NSString *key, id target)
{
  NSMenuItem *it = (NSMenuItem *)[menu addItemWithTitle: title
                                                 action: action
                                          keyEquivalent: (key ? key : @"")];
  [it setTarget: target];
  return it;
}

static NSMenu *addSubmenu(NSMenu *main, NSString *title)
{
  NSMenuItem *it = (NSMenuItem *)[main addItemWithTitle: title action: NULL
                                          keyEquivalent: @""];
  NSMenu *m = [[[NSMenu alloc] initWithTitle: title] autorelease];
  [main setSubmenu: m forItem: it];
  return m;
}

/* Text between prefix and the last " (" on a line of `fnt info`. */
static NSString *infoPath(NSString *line, NSString *prefix)
{
  NSString *rest;
  NSRange r;
  if (![line hasPrefix: prefix])
    return nil;
  rest = [line substringFromIndex: [prefix length]];
  r = [rest rangeOfString: @" (" options: NSBackwardsSearch];
  if (r.location != NSNotFound)
    rest = [rest substringToIndex: r.location];
  return [rest stringByTrimmingCharactersInSet:
                 [NSCharacterSet whitespaceCharacterSet]];
}

static NSArray *nonEmptyLines(NSString *s)
{
  NSMutableArray *a = [NSMutableArray array];
  NSEnumerator *e = [[s componentsSeparatedByString: @"\n"] objectEnumerator];
  NSString *l;
  while ((l = [e nextObject]) != nil)
    {
      l = [l stringByTrimmingCharactersInSet:
               [NSCharacterSet whitespaceCharacterSet]];
      if ([l length] > 0)
        [a addObject: l];
    }
  return a;
}

/* ------------------------------------------------------------------ */
@interface AppController (Private)
- (void) buildMenu;
- (void) buildWindow;
- (NSView *) buildAvailableTab: (NSRect)r;
- (NSView *) buildInstalledTab: (NSRect)r;
- (NSView *) buildInfoTab: (NSRect)r;
- (NSView *) buildConsoleTab: (NSRect)r;
- (void) computeDefaultPaths;
- (void) fnt: (NSArray *)args done: (SEL)sel context: (id)ctx
         log: (BOOL)log mutating: (BOOL)mut;
- (void) setStatus: (NSString *)s;
- (void) appendConsole: (NSString *)s;
- (void) applyFilter;
- (void) applyPackageFilter;
- (void) updateSample;
- (void) startPreview: (NSString *)name;
- (void) showText: (NSString *)text title: (NSString *)title;
- (void) openThing: (NSString *)thing;
- (BOOL) refuseIfMutating;
- (NSString *) selectedAvailableName;
- (NSDictionary *) selectedFile;
- (NSString *) selectedPackage;
@end

@implementation AppController

- (id) init
{
  if ((self = [super init]) != nil)
    {
      allResults = [NSMutableArray new];
      results = [NSMutableArray new];
      packages = [NSMutableArray new];
      allFiles = [NSMutableArray new];
      files = [NSMutableArray new];
      installedIndexes = [NSMutableSet new];
      banner = [@"" retain];
      fntVersion = [@"?" retain];
      [self computeDefaultPaths];
    }
  return self;
}

- (void) dealloc
{
  [allResults release];
  [results release];
  [packages release];
  [allFiles release];
  [files release];
  [installedIndexes release];
  [previewURL release];
  [pendingPreview release];
  [pendingIndexes release];
  [banner release];
  [fntVersion release];
  [targetDir release];
  [dataDir release];
  [window release];
  [super dealloc];
}

/* Mirrors fnt's own defaults; refined later from `fnt info`. */
- (void) computeDefaultPaths
{
  NSDictionary *env = [[NSProcessInfo processInfo] environment];
  NSString *base = [env objectForKey: @"XDG_DATA_HOME"];
  BOOL isDir = NO;

  if ([base length] == 0)
    base = [NSHomeDirectory() stringByAppendingPathComponent: @".local/share"];
  [targetDir release];
  [dataDir release];
  if ([[NSFileManager defaultManager] fileExistsAtPath: base
                                           isDirectory: &isDir] && isDir)
    {
      targetDir = [[base stringByAppendingPathComponent: @"fonts"] retain];
      dataDir = [[base stringByAppendingPathComponent: @"fnt"] retain];
    }
  else
    {
      targetDir = [[NSHomeDirectory() stringByAppendingPathComponent:
                                        @".fonts"] retain];
      dataDir = [[NSHomeDirectory() stringByAppendingPathComponent:
                                      @".fnt"] retain];
    }
  if (geteuid() == 0)
    {
      [targetDir release];
      targetDir = [@"/usr/local/share/fonts" retain];
    }
}

/* ------------------------------------------------------------------ */
/* Application delegate                                                */

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  [self buildMenu];
  [self buildWindow];
}

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *packagesFile;

  [window makeKeyAndOrderFront: self];
  if ([FNTRunner fntPath] == nil)
    {
      NSRunCriticalAlertPanel(@"fnt not found",
        @"FNT.app needs the fnt(1) script in your PATH (or set the FNTPath "
        @"default: defaults write FNT FNTPath /path/to/fnt).",
        @"OK", nil, nil);
      [self setStatus: @"fnt not found."];
      return;
    }
  [self fnt: [NSArray array] done: @selector(versionDone:) context: nil
        log: NO mutating: NO];
  [self refreshInfo: nil];
  [self refreshInstalled: nil];

  packagesFile = [dataDir stringByAppendingPathComponent: @"Packages.xz"];
  if (![fm fileExistsAtPath: packagesFile])
    {
      if (NSRunAlertPanel(@"No font index",
            @"The fnt package index has not been downloaded yet. "
            @"Update it now? (This downloads the Debian sid package list "
            @"and the Google Fonts indexes.)",
            @"Update", @"Later", nil) == NSAlertDefaultReturn)
        [self updateIndex: nil];
    }
  else
    [self doSearch: nil];
}

- (BOOL) applicationShouldTerminateAfterLastWindowClosed: (NSApplication *)a
{
  return YES;
}

/* ------------------------------------------------------------------ */
/* Menu                                                                */

- (void) buildMenu
{
  NSMenu *main = [[[NSMenu alloc] initWithTitle: @"FNT"] autorelease];
  NSMenu *m;

  m = addSubmenu(main, @"Info");
  addItem(m, @"About FNT...", @selector(showAbout:), nil, self);
  addItem(m, @"fnt Help...", @selector(showFntHelp:), @"?", self);
  addItem(m, @"fnt Info", @selector(refreshInfo:), nil, self);

  m = addSubmenu(main, @"Edit");
  addItem(m, @"Cut", @selector(cut:), @"x", nil);
  addItem(m, @"Copy", @selector(copy:), @"c", nil);
  addItem(m, @"Paste", @selector(paste:), @"v", nil);
  addItem(m, @"Select All", @selector(selectAll:), @"a", nil);

  m = addSubmenu(main, @"Fonts");
  addItem(m, @"Search...", @selector(focusSearch:), @"f", self);
  addItem(m, @"Update Index", @selector(updateIndex:), @"u", self);
  addItem(m, @"Preview", @selector(previewFont:), @"r", self);
  addItem(m, @"Install", @selector(installFont:), @"i", self);
  addItem(m, @"Refresh Installed", @selector(refreshInstalled:), @"l", self);
  addItem(m, @"Remove Font File", @selector(removeFile:), nil, self);
  addItem(m, @"Remove Package", @selector(removePackage:), nil, self);
  addItem(m, @"Font Info...", @selector(fontInfo:), @"t", self);
  addItem(m, @"Open Fonts Folder", @selector(openFontsFolder:), nil, self);
  addItem(m, @"Purge Everything...", @selector(purge:), nil, self);

  m = addSubmenu(main, @"Extras");
  addItem(m, @"Moo", @selector(moo:), nil, self);
  addItem(m, @"Wak", @selector(wak:), nil, self);
  addItem(m, @"Quak", @selector(quak:), nil, self);

  m = addSubmenu(main, @"Windows");
  addItem(m, @"Main Window", @selector(showMainWindow:), @"0", self);
  addItem(m, @"Console", @selector(showConsole:), @"k", self);
  addItem(m, @"Arrange in Front", @selector(arrangeInFront:), nil, nil);
  addItem(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m", nil);
  addItem(m, @"Close Window", @selector(performClose:), @"w", nil);
  [NSApp setWindowsMenu: m];

  addItem(main, @"Hide", @selector(hide:), @"h", NSApp);
  addItem(main, @"Quit", @selector(terminate:), @"q", NSApp);
  [NSApp setMainMenu: main];
}

- (BOOL) validateMenuItem: (id <NSMenuItem>)item
{
  SEL a = [item action];
  if (a == @selector(installFont:) || a == @selector(previewFont:))
    return [self selectedAvailableName] != nil
      && (a == @selector(previewFont:) || !mutating);
  if (a == @selector(removeFile:))
    return [self selectedFile] != nil && !mutating;
  if (a == @selector(removePackage:))
    return [self selectedPackage] != nil && !mutating;
  if (a == @selector(fontInfo:))
    return [self selectedFile] != nil;
  if (a == @selector(updateIndex:) || a == @selector(purge:))
    return !mutating;
  return YES;
}

/* ------------------------------------------------------------------ */
/* Window                                                              */

- (void) buildWindow
{
  NSRect frame = NSMakeRect(100, 100, 920, 640);
  NSView *cv;
  NSRect tr, cr;
  CGFloat W = frame.size.width, H = frame.size.height, x;
  NSTabViewItem *item;
  NSButton *b;

  window = [[NSWindow alloc]
             initWithContentRect: frame
                       styleMask: NSTitledWindowMask | NSClosableWindowMask
                                  | NSMiniaturizableWindowMask
                                  | NSResizableWindowMask
                         backing: NSBackingStoreBuffered
                           defer: NO];
  [window setTitle: @"FNT"];
  [window setMinSize: NSMakeSize(700, 460)];
  cv = [window contentView];

  /* top bar */
  [cv addSubview: makeLabel(@"Search:", NSMakeRect(10, H - 32, 55, 20))];
  [[[cv subviews] lastObject] setAutoresizingMask: NSViewMinYMargin];
  searchField = [[[NSTextField alloc] initWithFrame:
                   NSMakeRect(70, H - 34, 260, 24)] autorelease];
  [searchField setTarget: self];
  [searchField setAction: @selector(doSearch:)];
  [searchField setAutoresizingMask: NSViewMinYMargin];
  [[searchField cell] setPlaceholderString: @"font name or pattern"];
  [cv addSubview: searchField];

  sourcePopup = [[[NSPopUpButton alloc] initWithFrame:
                   NSMakeRect(340, H - 34, 130, 24) pullsDown: NO]
                  autorelease];
  [sourcePopup addItemWithTitle: @"All sources"];
  [sourcePopup addItemWithTitle: @"Debian"];
  [sourcePopup addItemWithTitle: @"Google Fonts"];
  [sourcePopup addItemWithTitle: @"Not installed"];
  [sourcePopup addItemWithTitle: @"Installed"];
  [sourcePopup setTarget: self];
  [sourcePopup setAction: @selector(filterChanged:)];
  [sourcePopup setAutoresizingMask: NSViewMinYMargin];
  [cv addSubview: sourcePopup];

  x = placeButton(cv, makeButton(@"Search", NSMakeRect(0, 0, 80, 24),
                                 self, @selector(doSearch:)),
                  480, H - 34, NSViewMinYMargin);

  b = makeButton(@"Update Index", NSMakeRect(0, 0, 110, 24),
                 self, @selector(updateIndex:));
  placeButton(cv, b, W - 10 - [b frame].size.width, H - 34,
              NSViewMinYMargin | NSViewMinXMargin);

  /* tabs */
  tabs = [[[NSTabView alloc] initWithFrame:
            NSMakeRect(6, 30, W - 12, H - 72)] autorelease];
  [tabs setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [cv addSubview: tabs];
  cr = [tabs contentRect];
  tr = NSMakeRect(0, 0, cr.size.width, cr.size.height);

  item = [[[NSTabViewItem alloc] initWithIdentifier: @"avail"] autorelease];
  [item setLabel: @"Available"];
  [item setView: [self buildAvailableTab: tr]];
  [tabs addTabViewItem: item];

  item = [[[NSTabViewItem alloc] initWithIdentifier: @"installed"]
           autorelease];
  [item setLabel: @"Installed"];
  [item setView: [self buildInstalledTab: tr]];
  [tabs addTabViewItem: item];

  item = [[[NSTabViewItem alloc] initWithIdentifier: @"info"] autorelease];
  [item setLabel: @"Info"];
  [item setView: [self buildInfoTab: tr]];
  [tabs addTabViewItem: item];

  item = [[[NSTabViewItem alloc] initWithIdentifier: @"console"]
           autorelease];
  [item setLabel: @"Console"];
  [item setView: [self buildConsoleTab: tr]];
  [tabs addTabViewItem: item];

  /* status bar */
  statusField = makeLabel(@"Ready.", NSMakeRect(10, 6, W - 150, 18));
  [statusField setAutoresizingMask: NSViewWidthSizable];
  [cv addSubview: statusField];
  spinner = [[[NSProgressIndicator alloc] initWithFrame:
               NSMakeRect(W - 130, 6, 120, 16)] autorelease];
  [spinner setIndeterminate: YES];
  [spinner setAutoresizingMask: NSViewMinXMargin];
  [spinner setHidden: YES];
  [cv addSubview: spinner];

  [window setInitialFirstResponder: searchField];
  /* Restore the saved frame only now, so the subviews (laid out for the
     default size above) get resized by their autoresizing masks. */
  [window setFrameAutosaveName: @"FNTMainWindow"];
  (void)x;
}

- (NSView *) buildAvailableTab: (NSRect)r
{
  NSView *v = [[[NSView alloc] initWithFrame: r] autorelease];
  NSSplitView *split;
  NSView *left, *right;
  CGFloat lw = floor(r.size.width * 0.42), rw = r.size.width - lw - 8;
  CGFloat h = r.size.height, x;

  [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  split = [[[NSSplitView alloc] initWithFrame: r] autorelease];
  [split setVertical: YES];
  [split setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];

  left = [[[NSView alloc] initWithFrame: NSMakeRect(0, 0, lw, h)]
           autorelease];
  availTable = makeTable(left, NSMakeRect(0, 26, lw, h - 26),
    [NSArray arrayWithObjects:
       @"name", @"Font package", @"220",
       @"source", @"Source", @"80",
       @"installed", @"Installed", @"60", nil], self);
  [availTable setDoubleAction: @selector(previewFont:)];
  availCount = makeLabel(@"", NSMakeRect(4, 4, lw - 8, 18));
  [availCount setAutoresizingMask: NSViewWidthSizable];
  [left addSubview: availCount];

  right = [[[NSView alloc] initWithFrame: NSMakeRect(lw + 8, 0, rw, h)]
            autorelease];
  previewTitle = makeLabel(@"Select a font and press Preview",
                           NSMakeRect(8, h - 24, rw - 16, 20));
  [previewTitle setFont: [NSFont boldSystemFontOfSize: 14]];
  [previewTitle setAutoresizingMask: NSViewWidthSizable | NSViewMinYMargin];
  [right addSubview: previewTitle];

  previewView = [[[NSImageView alloc] initWithFrame:
                   NSMakeRect(8, 64, rw - 16, h - 94)] autorelease];
  [previewView setImageFrameStyle: NSImageFrameGrayBezel];
  [previewView setImageScaling: NSScaleProportionally];
  [previewView setEditable: NO];
  [previewView setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [right addSubview: previewView];

  previewURLField = [[[NSTextField alloc] initWithFrame:
                       NSMakeRect(8, 38, rw - 16, 20)] autorelease];
  [previewURLField setEditable: NO];
  [previewURLField setSelectable: YES];
  [previewURLField setBezeled: NO];
  [previewURLField setDrawsBackground: NO];
  [previewURLField setStringValue: @""];
  [previewURLField setAutoresizingMask: NSViewWidthSizable];
  [right addSubview: previewURLField];

  x = placeButton(right, makeButton(@"Preview", NSMakeRect(0, 0, 80, 24),
                                    self, @selector(previewFont:)),
                  8, 8, NSViewMaxXMargin);
  x = placeButton(right, makeButton(@"Install", NSMakeRect(0, 0, 80, 24),
                                    self, @selector(installFont:)),
                  x, 8, NSViewMaxXMargin);
  x = placeButton(right, makeButton(@"Open Preview URL",
                                    NSMakeRect(0, 0, 130, 24),
                                    self, @selector(openPreviewURL:)),
                  x, 8, NSViewMaxXMargin);

  [split addSubview: left];
  [split addSubview: right];
  [split adjustSubviews];
  [v addSubview: split];
  return v;
}

- (NSView *) buildInstalledTab: (NSRect)r
{
  NSView *v = [[[NSView alloc] initWithFrame: r] autorelease];
  NSSplitView *split, *rsplit;
  NSView *left, *top, *bottom;
  CGFloat lw = 230, rw = r.size.width - lw - 8, h = r.size.height;
  CGFloat th = floor(h * 0.55), bh = h - th - 8, x;
  NSScrollView *sv;
  NSArray *sizes;
  NSUInteger i;

  [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  split = [[[NSSplitView alloc] initWithFrame: r] autorelease];
  [split setVertical: YES];
  [split setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];

  /* packages (fnt indexes) */
  left = [[[NSView alloc] initWithFrame: NSMakeRect(0, 0, lw, h)]
           autorelease];
  pkgTable = makeTable(left, NSMakeRect(0, 38, lw, h - 38),
    [NSArray arrayWithObjects: @"package", @"Package (index)", @"200", nil],
    self);
  placeButton(left, makeButton(@"Remove Package", NSMakeRect(0, 0, 120, 24),
                               self, @selector(removePackage:)),
              4, 6, NSViewMaxXMargin);

  rsplit = [[[NSSplitView alloc] initWithFrame:
              NSMakeRect(lw + 8, 0, rw, h)] autorelease];
  [rsplit setVertical: NO];

  /* files */
  top = [[[NSView alloc] initWithFrame: NSMakeRect(0, 0, rw, th)]
          autorelease];
  fileTable = makeTable(top, NSMakeRect(0, 38, rw, th - 38),
    [NSArray arrayWithObjects:
       @"file", @"Font file", @"280",
       @"glyphs", @"Glyphs", @"70",
       @"package", @"Package", @"160", nil], self);
  [fileTable setDoubleAction: @selector(fontInfo:)];
  x = placeButton(top, makeButton(@"Remove File", NSMakeRect(0, 0, 100, 24),
                                  self, @selector(removeFile:)),
                  4, 6, NSViewMaxXMargin);
  x = placeButton(top, makeButton(@"Font Info...", NSMakeRect(0, 0, 90, 24),
                                  self, @selector(fontInfo:)),
                  x, 6, NSViewMaxXMargin);
  x = placeButton(top, makeButton(@"Refresh", NSMakeRect(0, 0, 80, 24),
                                  self, @selector(refreshInstalled:)),
                  x, 6, NSViewMaxXMargin);
  x = placeButton(top, makeButton(@"Open Fonts Folder",
                                  NSMakeRect(0, 0, 130, 24),
                                  self, @selector(openFontsFolder:)),
                  x, 6, NSViewMaxXMargin);
  installedCount = makeLabel(@"", NSMakeRect(x + 6, 10, 200, 18));
  [installedCount setAutoresizingMask: NSViewWidthSizable];
  [top addSubview: installedCount];

  /* sample */
  bottom = [[[NSView alloc] initWithFrame: NSMakeRect(0, th + 8, rw, bh)]
             autorelease];
  [bottom addSubview: makeLabel(@"Sample:", NSMakeRect(4, bh - 26, 55, 20))];
  [[[bottom subviews] lastObject] setAutoresizingMask: NSViewMinYMargin];
  sampleField = [[[NSTextField alloc] initWithFrame:
                   NSMakeRect(62, bh - 28, rw - 160, 24)] autorelease];
  [sampleField setStringValue:
     @"The quick brown fox jumps over the lazy dog"];
  [sampleField setTarget: self];
  [sampleField setAction: @selector(sampleChanged:)];
  [sampleField setAutoresizingMask: NSViewWidthSizable | NSViewMinYMargin];
  [bottom addSubview: sampleField];
  sizePopup = [[[NSPopUpButton alloc] initWithFrame:
                 NSMakeRect(rw - 90, bh - 28, 86, 24) pullsDown: NO]
                autorelease];
  sizes = [NSArray arrayWithObjects: @"9", @"12", @"14", @"18", @"24",
                   @"36", @"48", @"64", @"72", @"96", nil];
  for (i = 0; i < [sizes count]; i++)
    [sizePopup addItemWithTitle: [sizes objectAtIndex: i]];
  [sizePopup selectItemWithTitle: @"24"];
  [sizePopup setTarget: self];
  [sizePopup setAction: @selector(sampleChanged:)];
  [sizePopup setAutoresizingMask: NSViewMinXMargin | NSViewMinYMargin];
  [bottom addSubview: sizePopup];
  sampleView = makeTextView(bottom, NSMakeRect(0, 0, rw, bh - 34), NO);
  sv = [sampleView enclosingScrollView];
  (void)sv;

  [rsplit addSubview: top];
  [rsplit addSubview: bottom];
  [rsplit adjustSubviews];

  [split addSubview: left];
  [split addSubview: rsplit];
  [split adjustSubviews];
  [v addSubview: split];
  return v;
}

- (NSView *) buildInfoTab: (NSRect)r
{
  NSView *v = [[[NSView alloc] initWithFrame: r] autorelease];
  CGFloat x;

  [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  infoView = makeTextView(v, NSMakeRect(0, 38, r.size.width,
                                        r.size.height - 38), YES);
  x = placeButton(v, makeButton(@"Refresh", NSMakeRect(0, 0, 80, 24),
                                self, @selector(refreshInfo:)),
                  4, 6, NSViewMaxXMargin);
  x = placeButton(v, makeButton(@"fnt Help", NSMakeRect(0, 0, 80, 24),
                                self, @selector(showFntHelp:)),
                  x, 6, NSViewMaxXMargin);
  x = placeButton(v, makeButton(@"Open Fonts Folder",
                                NSMakeRect(0, 0, 130, 24),
                                self, @selector(openFontsFolder:)),
                  x, 6, NSViewMaxXMargin);
  x = placeButton(v, makeButton(@"Update Index", NSMakeRect(0, 0, 110, 24),
                                self, @selector(updateIndex:)),
                  x, 6, NSViewMaxXMargin);
  {
    NSButton *b = makeButton(@"Purge Everything...",
                             NSMakeRect(0, 0, 140, 24),
                             self, @selector(purge:));
    placeButton(v, b, r.size.width - 4 - [b frame].size.width, 6,
                NSViewMinXMargin);
  }
  return v;
}

- (NSView *) buildConsoleTab: (NSRect)r
{
  NSView *v = [[[NSView alloc] initWithFrame: r] autorelease];
  CGFloat W = r.size.width;
  NSButton *run, *clear;

  [v setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  consoleView = makeTextView(v, NSMakeRect(0, 38, W, r.size.height - 38),
                             YES);
  [v addSubview: makeLabel(@"fnt", NSMakeRect(6, 10, 28, 18))];
  cmdField = [[[NSTextField alloc] initWithFrame:
                NSMakeRect(36, 6, W - 220, 24)] autorelease];
  [cmdField setTarget: self];
  [cmdField setAction: @selector(runCommand:)];
  [cmdField setAutoresizingMask: NSViewWidthSizable];
  [[cmdField cell] setPlaceholderString:
     @"update | list [index] | info | help | install|remove|preview|search font"];
  [v addSubview: cmdField];
  run = makeButton(@"Run", NSMakeRect(0, 0, 70, 24),
                   self, @selector(runCommand:));
  clear = makeButton(@"Clear", NSMakeRect(0, 0, 70, 24),
                     self, @selector(clearConsole:));
  placeButton(v, clear, W - 4 - [clear frame].size.width, 6,
              NSViewMinXMargin);
  placeButton(v, run, W - 10 - [clear frame].size.width
              - [run frame].size.width, 6, NSViewMinXMargin);
  return v;
}

/* ------------------------------------------------------------------ */
/* Job plumbing                                                        */

- (void) setStatus: (NSString *)s
{
  [statusField setStringValue: s];
}

- (void) appendConsole: (NSString *)s
{
  NSTextStorage *ts = [consoleView textStorage];
  NSDictionary *attrs = [NSDictionary dictionaryWithObject:
                           [NSFont userFixedPitchFontOfSize: 11]
                                                    forKey: NSFontAttributeName];
  NSAttributedString *as = [[[NSAttributedString alloc]
                              initWithString: s attributes: attrs]
                             autorelease];
  [ts appendAttributedString: as];
  [consoleView scrollRangeToVisible: NSMakeRange([ts length], 0)];
}

- (void) consoleChunk: (NSString *)chunk
{
  [self appendConsole: chunk];
}

- (void) fnt: (NSArray *)args done: (SEL)sel context: (id)ctx
         log: (BOOL)log mutating: (BOOL)mut
{
  NSMutableDictionary *job = [NSMutableDictionary dictionary];

  if (sel != NULL)
    [job setObject: NSStringFromSelector(sel) forKey: JobSel];
  if (ctx != nil)
    [job setObject: ctx forKey: JobCtx];
  [job setObject: [NSNumber numberWithBool: log] forKey: JobLog];
  [job setObject: [NSNumber numberWithBool: mut] forKey: JobMut];
  if (mut)
    mutating = YES;
  if (busy++ == 0)
    {
      [spinner setHidden: NO];
      [spinner startAnimation: self];
    }
  if (log)
    [self appendConsole: [NSString stringWithFormat: @"$ fnt %@\n",
                                   [args componentsJoinedByString: @" "]]];
  [FNTRunner runFnt: args target: self
           progress: (log ? @selector(consoleChunk:) : NULL)
               done: @selector(jobFinished:)
            context: job];
}

- (void) jobFinished: (NSDictionary *)d
{
  NSDictionary *job = [d objectForKey: FNTContextKey];
  NSString *selName = [job objectForKey: JobSel];
  int st = [[d objectForKey: FNTStatusKey] intValue];
  NSString *out = [d objectForKey: FNTOutputKey];

  if ([[job objectForKey: JobLog] boolValue])
    {
      if ([out length] > 0 && ![out hasSuffix: @"\n"])
        [self appendConsole: @"\n"];
      [self appendConsole: [NSString stringWithFormat: @"[exit %d]\n\n", st]];
    }
  if ([[job objectForKey: JobMut] boolValue])
    mutating = NO;
  if (--busy == 0)
    {
      [spinner stopAnimation: self];
      [spinner setHidden: YES];
    }
  if (selName != nil)
    {
      NSMutableDictionary *r = [NSMutableDictionary dictionaryWithDictionary: d];
      id ctx = [job objectForKey: JobCtx];
      if (ctx != nil)
        [r setObject: ctx forKey: FNTContextKey];
      else
        [r removeObjectForKey: FNTContextKey];
      [self performSelector: NSSelectorFromString(selName) withObject: r];
    }
}

- (BOOL) refuseIfMutating
{
  if (mutating)
    {
      NSRunAlertPanel(@"Busy",
        @"Another install, remove or update operation is still running. "
        @"Please wait until it has finished.", @"OK", nil, nil);
      return YES;
    }
  return NO;
}

- (void) showText: (NSString *)text title: (NSString *)title
{
  NSPanel *p = [[NSPanel alloc]
                 initWithContentRect: NSMakeRect(200, 200, 600, 420)
                           styleMask: NSTitledWindowMask | NSClosableWindowMask
                                      | NSResizableWindowMask
                             backing: NSBackingStoreBuffered
                               defer: NO];
  NSTextView *tv = makeTextView([p contentView],
                                [[p contentView] bounds], YES);
  [p setTitle: title];
  [p setReleasedWhenClosed: YES];
  [tv setString: text];
  [p center];
  [p makeKeyAndOrderFront: self];
}

- (void) openThing: (NSString *)thing
{
  NSString *xdg = [FNTRunner findTool: @"xdg-open"];
  if (xdg != nil)
    [FNTRunner runTool: xdg args: [NSArray arrayWithObject: thing]
                target: nil progress: NULL done: NULL context: nil];
  else if ([thing hasPrefix: @"http"])
    [[NSWorkspace sharedWorkspace] openURL: [NSURL URLWithString: thing]];
  else
    [[NSWorkspace sharedWorkspace] openFile: thing];
}

/* ------------------------------------------------------------------ */
/* Version / Info / Help                                               */

- (void) versionDone: (NSDictionary *)d
{
  NSString *out = [d objectForKey: FNTOutputKey];
  NSArray *lines = nonEmptyLines(out);
  if ([lines count] > 0)
    {
      NSArray *words = [[lines objectAtIndex: 0]
                         componentsSeparatedByString: @" "];
      ASSIGN(fntVersion, [words lastObject]);
    }
  ASSIGN(banner, out);
  [window setTitle: [NSString stringWithFormat: @"FNT — fnt %@", fntVersion]];
  [self refreshInfo: nil];
}

- (void) refreshInfo: (id)sender
{
  [self fnt: [NSArray arrayWithObject: @"info"]
       done: @selector(infoDone:) context: nil log: (sender != nil)
   mutating: NO];
}

- (void) infoDone: (NSDictionary *)d
{
  NSString *out = [d objectForKey: FNTOutputKey];
  NSMutableString *s = [NSMutableString string];
  NSEnumerator *e = [nonEmptyLines(out) objectEnumerator];
  NSArray *tools;
  NSString *l, *t;
  NSUInteger i;

  while ((l = [e nextObject]) != nil)
    {
      NSString *p;
      if ((p = infoPath(l, @"FNTDATA ")) != nil && [p length] > 0)
        ASSIGN(dataDir, p);
      if ((p = infoPath(l, @"TARGET ")) != nil && [p length] > 0)
        ASSIGN(targetDir, p);
    }

  [s appendString: banner];
  if (![s hasSuffix: @"\n"])
    [s appendString: @"\n"];
  [s appendString: @"\n"];
  [s appendString: out];
  if (![s hasSuffix: @"\n"])
    [s appendString: @"\n"];
  [s appendFormat: @"\nfnt script  %@\n", [FNTRunner fntPath]];
  [s appendFormat: @"Font target %@\nfnt data    %@\n", targetDir, dataDir];
  [s appendString: @"\nHelper tools:\n"];
  tools = [NSArray arrayWithObjects: @"md5sum", @"ar", @"awk", @"sed",
                   @"curl", @"wget", @"file", @"otfinfo", @"tar", @"unxz",
                   @"xzcat", @"xz", @"chafa", @"timg", @"convert",
                   @"fc-cache", @"fc-scan", @"lolcat", nil];
  for (i = 0; i < [tools count]; i++)
    {
      t = [FNTRunner findTool: [tools objectAtIndex: i]];
      [s appendFormat: @"  %@ %@\n",
         [[tools objectAtIndex: i] stringByPaddingToLength: 10
                                                withString: @" "
                                           startingAtIndex: 0],
         t ? t : @"(not found)"];
    }
  [infoView setString: s];
}

- (void) showFntHelp: (id)sender
{
  [self fnt: [NSArray arrayWithObject: @"help"]
       done: @selector(textPanelDone:) context: @"fnt Help"
        log: NO mutating: NO];
}

- (void) textPanelDone: (NSDictionary *)d
{
  [self showText: [d objectForKey: FNTOutputKey]
           title: [d objectForKey: FNTContextKey]];
}

- (void) moo: (id)sender
{
  [self fnt: [NSArray arrayWithObject: @"moo"]
       done: @selector(textPanelDone:) context: @"Moo" log: YES mutating: NO];
}

- (void) wak: (id)sender
{
  [self fnt: [NSArray arrayWithObject: @"wak"]
       done: @selector(textPanelDone:) context: @"Wak" log: YES mutating: NO];
}

- (void) quak: (id)sender
{
  [self fnt: [NSArray arrayWithObject: @"quak"]
       done: @selector(textPanelDone:) context: @"Quak" log: YES mutating: NO];
}

- (void) showAbout: (id)sender
{
  NSDictionary *opts = [NSDictionary dictionaryWithObjectsAndKeys:
    @"FNT", @"ApplicationName",
    [NSString stringWithFormat: @"1.0 (fnt %@)", fntVersion],
    @"ApplicationVersion",
    @"Graphical front-end for fnt(1), APT for fonts.\n"
    @"fnt by Alex Myczko and Christopher Bock\n"
    @"fnt: https://github.com/alexmyczko/fnt", @"ApplicationDescription",
    nil];
  [NSApp orderFrontStandardInfoPanelWithOptions: opts];
}

- (void) showMainWindow: (id)sender
{
  [window makeKeyAndOrderFront: self];
}

- (void) showConsole: (id)sender
{
  [window makeKeyAndOrderFront: self];
  [tabs selectTabViewItemWithIdentifier: @"console"];
  [window makeFirstResponder: cmdField];
}

- (void) focusSearch: (id)sender
{
  [window makeKeyAndOrderFront: self];
  [tabs selectTabViewItemWithIdentifier: @"avail"];
  [window makeFirstResponder: searchField];
}

/* ------------------------------------------------------------------ */
/* Update                                                              */

- (void) updateIndex: (id)sender
{
  if ([self refuseIfMutating])
    return;
  [self setStatus: @"Updating font index from Debian sid and Google Fonts..."];
  [self fnt: [NSArray arrayWithObject: @"update"]
       done: @selector(updateDone:) context: nil log: YES mutating: YES];
}

- (void) updateDone: (NSDictionary *)d
{
  int st = [[d objectForKey: FNTStatusKey] intValue];
  if (st != 0)
    {
      [self setStatus: @"Index update failed."];
      NSRunAlertPanel(@"Update failed", @"%@", @"OK", nil, nil,
                      [d objectForKey: FNTOutputKey]);
      return;
    }
  [self setStatus: @"Font index updated."];
  [self doSearch: nil];
  [self refreshInfo: nil];
}

/* ------------------------------------------------------------------ */
/* Search / Available                                                  */

- (void) doSearch: (id)sender
{
  NSString *term = [[searchField stringValue] stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceCharacterSet]];
  NSMutableArray *args = [NSMutableArray arrayWithObject: @"search"];
  if ([term length] > 0)
    [args addObject: term];
  [self setStatus: [term length] ? [NSString stringWithFormat:
                     @"Searching for \"%@\"...", term]
                                 : @"Loading all available fonts..."];
  [self fnt: args done: @selector(searchDone:) context: term
        log: (sender != nil) mutating: NO];
}

- (void) searchDone: (NSDictionary *)d
{
  NSString *out = [d objectForKey: FNTOutputKey];
  NSString *term = [d objectForKey: FNTContextKey];
  NSEnumerator *e;
  NSString *l;
  NSMutableSet *seen = [NSMutableSet set];

  if ([out rangeOfString: @"Can't find any Data"].location != NSNotFound)
    {
      [allResults removeAllObjects];
      [self applyFilter];
      [self setStatus: @"No font index available. Use Update Index first."];
      return;
    }
  [allResults removeAllObjects];
  e = [nonEmptyLines(out) objectEnumerator];
  while ((l = [e nextObject]) != nil)
    {
      NSString *src;
      if ([l rangeOfString: @" "].location != NSNotFound || [seen member: l])
        continue;
      [seen addObject: l];
      if ([l hasPrefix: @"google-"])
        src = @"Google";
      else if ([l hasPrefix: @"fonts-"])
        src = @"Debian";
      else
        src = @"?";
      [allResults addObject: [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                l, @"name", src, @"source",
                                ([installedIndexes member: l] ? @"yes" : @""),
                                @"installed", nil]];
    }
  [self applyFilter];
  if ([term length] > 0)
    [self setStatus: [NSString stringWithFormat: @"%lu fonts match \"%@\".",
                               (unsigned long)[allResults count], term]];
  else
    [self setStatus: [NSString stringWithFormat: @"%lu fonts available.",
                               (unsigned long)[allResults count]]];
}

- (void) filterChanged: (id)sender
{
  [self applyFilter];
}

- (void) applyFilter
{
  NSInteger mode = [sourcePopup indexOfSelectedItem];
  NSEnumerator *e = [allResults objectEnumerator];
  NSMutableDictionary *r;
  NSArray *sd = [availTable sortDescriptors];

  [results removeAllObjects];
  while ((r = [e nextObject]) != nil)
    {
      NSString *src = [r objectForKey: @"source"];
      BOOL inst;
      [r setObject: ([installedIndexes member: [r objectForKey: @"name"]]
                       ? @"yes" : @"")
            forKey: @"installed"];
      inst = [[r objectForKey: @"installed"] length] > 0;
      if ((mode == 1 && ![src isEqual: @"Debian"])
          || (mode == 2 && ![src isEqual: @"Google"])
          || (mode == 3 && inst) || (mode == 4 && !inst))
        continue;
      [results addObject: r];
    }
  if ([sd count] > 0)
    [results sortUsingDescriptors: sd];
  [availTable reloadData];
  [availCount setStringValue: [NSString stringWithFormat:
     @"%lu of %lu fonts shown", (unsigned long)[results count],
     (unsigned long)[allResults count]]];
}

- (NSString *) selectedAvailableName
{
  NSInteger row = [availTable selectedRow];
  if (row < 0 || row >= (NSInteger)[results count])
    return nil;
  return [[results objectAtIndex: row] objectForKey: @"name"];
}

- (void) installFont: (id)sender
{
  NSString *name = [self selectedAvailableName];
  if (name == nil)
    {
      NSBeep();
      return;
    }
  if ([self refuseIfMutating])
    return;
  [self setStatus: [NSString stringWithFormat: @"Installing %@...", name]];
  [self fnt: [NSArray arrayWithObjects: @"install", name, nil]
       done: @selector(installDone:) context: name log: YES mutating: YES];
}

- (void) installDone: (NSDictionary *)d
{
  NSString *name = [d objectForKey: FNTContextKey];
  int st = [[d objectForKey: FNTStatusKey] intValue];
  NSString *out = [d objectForKey: FNTOutputKey];
  NSString *fc = [FNTRunner findTool: @"fc-cache"];

  if (st != 0)
    {
      [self setStatus: [NSString stringWithFormat: @"Installing %@ failed.",
                                 name]];
      NSRunAlertPanel(@"Install failed", @"fnt install %@ failed (exit %d):\n%@",
                      @"OK", nil, nil, name, st, out);
      return;
    }
  [self setStatus: [NSString stringWithFormat: @"%@ installed.", name]];
  if (fc != nil && targetDir != nil)
    [FNTRunner runTool: fc args: [NSArray arrayWithObject: targetDir]
                target: nil progress: NULL done: NULL context: nil];
  [self refreshInstalled: nil];
}

- (void) previewFont: (id)sender
{
  NSString *name = nil;

  if ([[[tabs selectedTabViewItem] identifier] isEqual: @"installed"])
    {
      NSString *pkg = [[self selectedFile] objectForKey: @"package"];
      if (pkg == nil)
        pkg = [self selectedPackage];
      if (pkg != nil && ![pkg isEqual: UnmanagedRow])
        name = pkg;
      if (name != nil)
        [tabs selectTabViewItemWithIdentifier: @"avail"];
    }
  if (name == nil)
    name = [self selectedAvailableName];
  if (name == nil)
    {
      NSBeep();
      return;
    }
  [self startPreview: name];
}

- (void) startPreview: (NSString *)name
{
  if (previewRunning)
    {
      ASSIGN(pendingPreview, name);
      return;
    }
  previewRunning = YES;
  [previewTitle setStringValue: [NSString stringWithFormat:
                                  @"%@ (loading preview...)", name]];
  [previewView setImage: nil];
  [previewURLField setStringValue: @""];
  [self setStatus: [NSString stringWithFormat: @"Fetching preview of %@...",
                             name]];
  [self appendConsole: [NSString stringWithFormat: @"$ fnt preview %@\n",
                                 name]];
  /* Not logged live: terminal image renderers (chafa) write ANSI art. */
  [self fnt: [NSArray arrayWithObjects: @"preview", name, nil]
       done: @selector(previewDone:) context: name log: NO mutating: NO];
}

- (void) previewDone: (NSDictionary *)d
{
  NSString *name = [d objectForKey: FNTContextKey];
  NSString *out = [d objectForKey: FNTOutputKey];
  NSString *file = [dataDir stringByAppendingPathComponent: @"preview.png"];
  NSData *data = [NSData dataWithContentsOfFile: file];
  NSImage *img = nil;
  NSRange r;

  previewRunning = NO;
  DESTROY(previewURL);
  r = [out rangeOfString: @"https://" options: NSBackwardsSearch];
  if (r.location != NSNotFound)
    {
      NSString *rest = [out substringFromIndex: r.location];
      NSRange ws = [rest rangeOfCharacterFromSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if (ws.location != NSNotFound)
        rest = [rest substringToIndex: ws.location];
      previewURL = [rest retain];
    }

  if ([data length] > 0)
    img = [[[NSImage alloc] initWithData: data] autorelease];
  if (img == nil && [data length] > 0)
    {
      /* e.g. WebP from the fnt preview mirror: convert with ImageMagick */
      NSString *conv = [FNTRunner findTool: @"convert"];
      if (conv == nil)
        conv = [FNTRunner findTool: @"magick"];
      if (conv != nil)
        {
          NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat: @"fnt-app-preview-%d.png",
                      [[NSProcessInfo processInfo] processIdentifier]]];
          int st;
          [FNTRunner runToolSync: conv
                            args: [NSArray arrayWithObjects: file,
                                     [@"png:" stringByAppendingString: tmp],
                                     nil]
                          status: &st];
          if (st == 0)
            img = [[[NSImage alloc] initWithData:
                      [NSData dataWithContentsOfFile: tmp]] autorelease];
          [[NSFileManager defaultManager] removeFileAtPath: tmp handler: nil];
        }
    }

  [self appendConsole: [NSString stringWithFormat: @"%@[exit %d]\n\n",
     previewURL ? [NSString stringWithFormat: @"%@: %@\n", name, previewURL]
                : @"", [[d objectForKey: FNTStatusKey] intValue]]];
  [previewTitle setStringValue: name];
  [previewURLField setStringValue: previewURL ? previewURL : @""];
  if (img != nil)
    {
      [previewView setImage: img];
      [self setStatus: [NSString stringWithFormat: @"Preview of %@.", name]];
    }
  else
    {
      [previewTitle setStringValue: [NSString stringWithFormat:
                                      @"%@ (no preview available)", name]];
      [self setStatus: [NSString stringWithFormat:
                          @"Couldn't retrieve a preview for %@.", name]];
    }

  if (pendingPreview != nil)
    {
      NSString *next = [[pendingPreview retain] autorelease];
      DESTROY(pendingPreview);
      [self startPreview: next];
    }
}

- (void) openPreviewURL: (id)sender
{
  if (previewURL == nil)
    {
      NSBeep();
      return;
    }
  [self openThing: previewURL];
}

/* ------------------------------------------------------------------ */
/* Installed                                                           */

- (void) refreshInstalled: (id)sender
{
  [self setStatus: @"Listing installed fonts..."];
  [self fnt: [NSArray arrayWithObjects: @"list", @"index", nil]
       done: @selector(listIndexDone:) context: nil log: (sender != nil)
   mutating: NO];
}

- (void) listIndexDone: (NSDictionary *)d
{
  ASSIGN(pendingIndexes, [d objectForKey: FNTOutputKey]);
  [self fnt: [NSArray arrayWithObject: @"list"]
       done: @selector(listDone:) context: nil log: NO mutating: NO];
}

- (void) listDone: (NSDictionary *)d
{
  NSString *out = [d objectForKey: FNTOutputKey];
  NSString *oldPkg = [[[self selectedPackage] retain] autorelease];
  NSEnumerator *e;
  NSString *l;
  BOOL unmanaged = NO;
  NSMutableArray *idx;
  NSUInteger row;

  [installedIndexes removeAllObjects];
  [installedIndexes addObjectsFromArray: nonEmptyLines(pendingIndexes)];
  DESTROY(pendingIndexes);

  [allFiles removeAllObjects];
  e = [nonEmptyLines(out) objectEnumerator];
  while ((l = [e nextObject]) != nil)
    {
      /* "<index>: <file> [<glyphs>]" */
      NSRange colon = [l rangeOfString: @": "];
      NSRange br = [l rangeOfString: @" [" options: NSBackwardsSearch];
      NSString *pkg, *file, *glyphs;
      if (colon.location == NSNotFound || br.location == NSNotFound
          || br.location < NSMaxRange(colon) || ![l hasSuffix: @"]"])
        continue;
      pkg = [l substringToIndex: colon.location];
      file = [l substringWithRange: NSMakeRange(NSMaxRange(colon),
                                    br.location - NSMaxRange(colon))];
      glyphs = [l substringWithRange: NSMakeRange(NSMaxRange(br),
                                      [l length] - NSMaxRange(br) - 1)];
      if ([pkg isEqual: UnmanagedRow])
        unmanaged = YES;
      [allFiles addObject: [NSDictionary dictionaryWithObjectsAndKeys:
         pkg, @"package", file, @"file",
         [NSNumber numberWithInt: [glyphs intValue]], @"glyphs",
         [targetDir stringByAppendingPathComponent: file], @"path", nil]];
    }

  idx = [NSMutableArray arrayWithArray:
           [[installedIndexes allObjects]
             sortedArrayUsingSelector: @selector(compare:)]];
  [packages removeAllObjects];
  [packages addObject: AllFontsRow];
  [packages addObjectsFromArray: idx];
  if (unmanaged)
    [packages addObject: UnmanagedRow];
  [pkgTable reloadData];
  row = oldPkg ? [packages indexOfObject: oldPkg] : 0;
  if (row == NSNotFound)
    row = 0;
  [pkgTable selectRow: row byExtendingSelection: NO];
  [self applyPackageFilter];
  [self applyFilter];   /* refresh "Installed" column of available list */
  [self setStatus: [NSString stringWithFormat:
     @"%lu fnt packages, %lu font files installed in %@.",
     (unsigned long)[idx count], (unsigned long)[allFiles count], targetDir]];
}

- (NSString *) selectedPackage
{
  NSInteger row = [pkgTable selectedRow];
  NSString *p;
  if (row < 0 || row >= (NSInteger)[packages count])
    return nil;
  p = [packages objectAtIndex: row];
  if ([p isEqual: AllFontsRow])
    return nil;
  return p;
}

- (void) applyPackageFilter
{
  NSString *pkg = [self selectedPackage];
  NSEnumerator *e = [allFiles objectEnumerator];
  NSDictionary *f;
  NSArray *sd = [fileTable sortDescriptors];

  [files removeAllObjects];
  while ((f = [e nextObject]) != nil)
    if (pkg == nil || [[f objectForKey: @"package"] isEqual: pkg])
      [files addObject: f];
  if ([sd count] > 0)
    [files sortUsingDescriptors: sd];
  [fileTable deselectAll: nil];
  [fileTable reloadData];
  [installedCount setStringValue: [NSString stringWithFormat: @"%lu files",
                                            (unsigned long)[files count]]];
  [self updateSample];
}

- (NSDictionary *) selectedFile
{
  NSInteger row = [fileTable selectedRow];
  if (row < 0 || row >= (NSInteger)[files count])
    return nil;
  return [files objectAtIndex: row];
}

- (void) removePackage: (id)sender
{
  NSString *pkg = [self selectedPackage];
  NSUInteger n = 0;
  NSEnumerator *e = [allFiles objectEnumerator];
  NSDictionary *f;

  if (pkg == nil)
    {
      NSRunAlertPanel(@"Remove Package", @"Select a package on the left "
                      @"first.", @"OK", nil, nil);
      return;
    }
  if ([pkg isEqual: UnmanagedRow])
    {
      NSRunAlertPanel(@"Remove Package", @"These fonts were not installed "
                      @"by fnt and cannot be removed by it.", @"OK", nil, nil);
      return;
    }
  if ([self refuseIfMutating])
    return;
  while ((f = [e nextObject]) != nil)
    if ([[f objectForKey: @"package"] isEqual: pkg])
      n++;
  if (NSRunAlertPanel(@"Remove Package",
        @"Remove %@ and its %lu font file(s) from %@?", @"Remove",
        @"Cancel", nil, pkg, (unsigned long)n, targetDir)
      != NSAlertDefaultReturn)
    return;
  [self setStatus: [NSString stringWithFormat: @"Removing %@...", pkg]];
  [self fnt: [NSArray arrayWithObjects: @"remove", pkg, nil]
       done: @selector(removeDone:) context: pkg log: YES mutating: YES];
}

- (void) removeFile: (id)sender
{
  NSDictionary *f = [self selectedFile];
  NSString *pkg = [f objectForKey: @"package"];
  NSString *file = [f objectForKey: @"file"];

  if (f == nil)
    {
      NSBeep();
      return;
    }
  if ([pkg isEqual: UnmanagedRow])
    {
      NSRunAlertPanel(@"Remove File", @"%@ was not installed by fnt and "
                      @"cannot be removed by it.", @"OK", nil, nil, file);
      return;
    }
  if ([self refuseIfMutating])
    return;
  if (NSRunAlertPanel(@"Remove File", @"Remove %@ (package %@)?",
                      @"Remove", @"Cancel", nil, file, pkg)
      != NSAlertDefaultReturn)
    return;
  [self setStatus: [NSString stringWithFormat: @"Removing %@...", file]];
  [self fnt: [NSArray arrayWithObjects: @"remove", pkg, file, nil]
       done: @selector(removeDone:) context: file log: YES mutating: YES];
}

- (void) removeDone: (NSDictionary *)d
{
  NSString *what = [d objectForKey: FNTContextKey];
  int st = [[d objectForKey: FNTStatusKey] intValue];
  NSString *fc = [FNTRunner findTool: @"fc-cache"];

  if (st != 0)
    NSRunAlertPanel(@"Remove failed", @"fnt remove %@ failed (exit %d):\n%@",
                    @"OK", nil, nil, what, st, [d objectForKey: FNTOutputKey]);
  else
    [self setStatus: [NSString stringWithFormat: @"%@ removed.", what]];
  if (fc != nil && targetDir != nil)
    [FNTRunner runTool: fc args: [NSArray arrayWithObject: targetDir]
                target: nil progress: NULL done: NULL context: nil];
  [self refreshInstalled: nil];
}

- (void) fontInfo: (id)sender
{
  NSDictionary *f = [self selectedFile];
  NSString *path = [f objectForKey: @"path"];
  NSString *otf = [FNTRunner findTool: @"otfinfo"];
  NSString *fcs = [FNTRunner findTool: @"fc-scan"];
  NSMutableString *s;
  int st;

  if (f == nil)
    {
      NSBeep();
      return;
    }
  s = [NSMutableString stringWithFormat:
         @"File:     %@\nPackage:  %@\nGlyphs:   %@\n\n", path,
         [f objectForKey: @"package"], [f objectForKey: @"glyphs"]];
  if (otf != nil)
    {
      [s appendString: @"--- otfinfo -i (font information) ---\n"];
      [s appendString: [FNTRunner runToolSync: otf
        args: [NSArray arrayWithObjects: @"-i", path, nil] status: &st]];
      [s appendString: @"\n--- otfinfo -s (scripts) ---\n"];
      [s appendString: [FNTRunner runToolSync: otf
        args: [NSArray arrayWithObjects: @"-s", path, nil] status: &st]];
      [s appendString: @"\n--- otfinfo -f (features) ---\n"];
      [s appendString: [FNTRunner runToolSync: otf
        args: [NSArray arrayWithObjects: @"-f", path, nil] status: &st]];
      [s appendString: @"\n--- otfinfo -t (tables) ---\n"];
      [s appendString: [FNTRunner runToolSync: otf
        args: [NSArray arrayWithObjects: @"-t", path, nil] status: &st]];
    }
  if (fcs != nil)
    {
      [s appendString: @"\n--- fc-scan ---\n"];
      [s appendString: [FNTRunner runToolSync: fcs
        args: [NSArray arrayWithObjects: @"--format",
                 @"family: %{family}\nstyle: %{style}\n"
                 @"postscriptname: %{postscriptname}\n"
                 @"weight: %{weight}\nslant: %{slant}\nspacing: %{spacing}\n"
                 @"fontformat: %{fontformat}\nlang: %{lang}\n",
                 path, nil] status: &st]];
    }
  [self showText: s title: [f objectForKey: @"file"]];
}

- (void) openFontsFolder: (id)sender
{
  [[NSFileManager defaultManager] createDirectoryAtPath: targetDir
                                             attributes: nil];
  [self openThing: targetDir];
}

- (void) sampleChanged: (id)sender
{
  [self updateSample];
}

- (void) updateSample
{
  NSDictionary *f = [self selectedFile];
  NSString *fcs = [FNTRunner findTool: @"fc-scan"];
  CGFloat size = [[sizePopup titleOfSelectedItem] floatValue];
  NSString *sample = [sampleField stringValue];
  NSMutableAttributedString *as;
  NSFont *font = nil, *label = [NSFont systemFontOfSize: 11];
  NSString *ps = nil, *family = nil, *style = nil, *note;
  NSString *text;

  as = [[[NSMutableAttributedString alloc] init] autorelease];
  if (f == nil)
    {
      [as appendAttributedString: [[[NSAttributedString alloc]
         initWithString: @"Select a font file to see a sample."
             attributes: [NSDictionary dictionaryWithObject: label
                                     forKey: NSFontAttributeName]]
          autorelease]];
      [[sampleView textStorage] setAttributedString: as];
      return;
    }
  if (fcs != nil)
    {
      int st;
      NSArray *parts = [[FNTRunner runToolSync: fcs
        args: [NSArray arrayWithObjects: @"--format",
                 @"%{postscriptname}\t%{family[0]}\t%{style[0]}\n",
                 [f objectForKey: @"path"], nil] status: &st]
        componentsSeparatedByString: @"\t"];
      if (st == 0 && [parts count] >= 3)
        {
          ps = [parts objectAtIndex: 0];
          family = [parts objectAtIndex: 1];
          style = [[parts objectAtIndex: 2] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
  if ([ps length] > 0)
    font = [NSFont fontWithName: ps size: size];
  if (font == nil && [family length] > 0)
    font = [NSFont fontWithName: family size: size];
  if (font == nil && [family length] > 0)
    font = [[NSFontManager sharedFontManager] fontWithFamily: family
                                                      traits: 0
                                                      weight: 5
                                                        size: size];
  if (font != nil)
    note = [NSString stringWithFormat: @"%@ — %@ %@ (%@), %.0f pt\n\n",
                     [f objectForKey: @"file"], family ? family : @"",
                     style ? style : @"", ps ? ps : @"", size];
  else
    {
      note = [NSString stringWithFormat:
        @"%@ — %@ %@\nThis font is not (yet) known to the GNUstep font "
        @"backend; restart FNT.app after installing to render it. "
        @"Showing the system font instead.\n\n",
        [f objectForKey: @"file"], family ? family : @"?",
        style ? style : @""];
      font = [NSFont userFontOfSize: size];
    }
  [as appendAttributedString: [[[NSAttributedString alloc]
     initWithString: note
         attributes: [NSDictionary dictionaryWithObject: label
                                                 forKey: NSFontAttributeName]]
      autorelease]];
  text = [NSString stringWithFormat:
    @"%@\n\nABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n"
    @"0123456789 !\"#$%%&'()*+,-./:;<=>?@[\\]^_`{|}~\n"
    @"ÀÉÎÕÜ àéîõü ß Æ Ø Å ç ñ € £ ¥ © ®", sample];
  [as appendAttributedString: [[[NSAttributedString alloc]
     initWithString: text
         attributes: [NSDictionary dictionaryWithObject: font
                                                 forKey: NSFontAttributeName]]
      autorelease]];
  [[sampleView textStorage] setAttributedString: as];
}

/* ------------------------------------------------------------------ */
/* Purge                                                               */

- (void) purge: (id)sender
{
  if ([self refuseIfMutating])
    return;
  if (NSRunCriticalAlertPanel(@"Purge Everything",
        @"This removes the whole font directory\n  %@\nand the fnt data "
        @"directory\n  %@\nincluding fonts NOT installed by fnt! "
        @"This cannot be undone.", @"Cancel", @"Purge", nil,
        targetDir, dataDir) != NSAlertAlternateReturn)
    return;
  if (NSRunCriticalAlertPanel(@"Purge Everything",
        @"Are you really sure?", @"Cancel", @"Yes, I am sure", nil)
      != NSAlertAlternateReturn)
    return;
  [self setStatus: @"Purging..."];
  [self fnt: [NSArray arrayWithObjects: @"purge", @"yes-i-am-sure", nil]
       done: @selector(purgeDone:) context: nil log: YES mutating: YES];
}

- (void) purgeDone: (NSDictionary *)d
{
  [self setStatus: @"Purged fonts and fnt data."];
  [allResults removeAllObjects];
  [self applyFilter];
  [self refreshInstalled: nil];
  [self refreshInfo: nil];
}

/* ------------------------------------------------------------------ */
/* Console                                                             */

- (void) runCommand: (id)sender
{
  NSString *line = [cmdField stringValue];
  NSMutableArray *args = [NSMutableArray array];
  NSEnumerator *e = [[line componentsSeparatedByCharactersInSet:
                             [NSCharacterSet whitespaceCharacterSet]]
                      objectEnumerator];
  NSString *w, *cmd;
  BOOL mut;

  while ((w = [e nextObject]) != nil)
    if ([w length] > 0)
      [args addObject: w];
  if ([args count] > 0 && [[args objectAtIndex: 0] isEqual: @"fnt"])
    [args removeObjectAtIndex: 0];
  cmd = [args count] ? [args objectAtIndex: 0] : @"";
  mut = [[NSArray arrayWithObjects: @"install", @"-i", @"remove", @"-r",
                  @"update", @"-u", @"purge", nil] containsObject: cmd];
  if (mut && [self refuseIfMutating])
    return;
  [cmdField setStringValue: @""];
  [self fnt: args done: @selector(consoleDone:)
    context: [NSNumber numberWithBool: mut] log: YES mutating: mut];
}

- (void) consoleDone: (NSDictionary *)d
{
  NSArray *args = [d objectForKey: FNTArgsKey];
  NSString *cmd = [args count] ? [args objectAtIndex: 0] : @"";

  if ([[d objectForKey: FNTContextKey] boolValue])
    {
      [self refreshInstalled: nil];
      [self refreshInfo: nil];
      if ([cmd isEqual: @"update"] || [cmd isEqual: @"-u"])
        [self doSearch: nil];
    }
}

- (void) clearConsole: (id)sender
{
  [consoleView setString: @""];
}

/* ------------------------------------------------------------------ */
/* Table data sources                                                  */

- (NSInteger) numberOfRowsInTableView: (NSTableView *)tv
{
  if (tv == availTable)
    return [results count];
  if (tv == pkgTable)
    return [packages count];
  if (tv == fileTable)
    return [files count];
  return 0;
}

- (id) tableView: (NSTableView *)tv
objectValueForTableColumn: (NSTableColumn *)col
             row: (NSInteger)row
{
  NSString *ident = [col identifier];
  if (tv == availTable && row < (NSInteger)[results count])
    return [[results objectAtIndex: row] objectForKey: ident];
  if (tv == pkgTable && row < (NSInteger)[packages count])
    return [packages objectAtIndex: row];
  if (tv == fileTable && row < (NSInteger)[files count])
    return [[files objectAtIndex: row] objectForKey: ident];
  return nil;
}

- (void) tableView: (NSTableView *)tv
sortDescriptorsDidChange: (NSArray *)old
{
  if (tv == availTable)
    {
      [results sortUsingDescriptors: [tv sortDescriptors]];
      [tv reloadData];
    }
  else if (tv == fileTable)
    {
      [files sortUsingDescriptors: [tv sortDescriptors]];
      [tv reloadData];
    }
}

- (void) tableViewSelectionDidChange: (NSNotification *)n
{
  NSTableView *tv = [n object];
  if (tv == pkgTable)
    [self applyPackageFilter];
  else if (tv == fileTable)
    [self updateSample];
}

@end
