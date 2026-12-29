/* AppController - main window of FNT.app, a GNUstep front-end for fnt(1). */
#import <AppKit/AppKit.h>

@interface AppController : NSObject
{
  NSWindow *window;

  /* top bar / status */
  NSTextField *searchField;
  NSPopUpButton *sourcePopup;
  NSTextField *statusField;
  NSProgressIndicator *spinner;
  NSTabView *tabs;

  /* Available tab */
  NSTableView *availTable;
  NSMutableArray *allResults;     /* dicts: name, source, installed */
  NSMutableArray *results;        /* filtered view of allResults */
  NSTextField *availCount;
  NSTextField *previewTitle;
  NSImageView *previewView;
  NSTextField *previewURLField;
  NSString *previewURL;
  NSString *pendingPreview;
  BOOL previewRunning;

  /* Installed tab */
  NSTableView *pkgTable;
  NSTableView *fileTable;
  NSMutableArray *packages;       /* NSString */
  NSMutableArray *allFiles;       /* dicts: file, package, glyphs, path */
  NSMutableArray *files;          /* filtered */
  NSMutableSet *installedIndexes;
  NSTextField *installedCount;
  NSTextField *sampleField;
  NSPopUpButton *sizePopup;
  NSTextView *sampleView;
  NSString *pendingIndexes;       /* output of `fnt list index` awaiting `fnt list` */

  /* Info tab */
  NSTextView *infoView;
  NSString *banner;

  /* Console tab */
  NSTextView *consoleView;
  NSTextField *cmdField;

  NSString *fntVersion;
  NSString *targetDir;
  NSString *dataDir;
  int busy;
  BOOL mutating;
}

/* top bar */
- (void) doSearch: (id)sender;
- (void) filterChanged: (id)sender;
- (void) updateIndex: (id)sender;

/* Available */
- (void) previewFont: (id)sender;
- (void) installFont: (id)sender;
- (void) openPreviewURL: (id)sender;

/* Installed */
- (void) refreshInstalled: (id)sender;
- (void) removePackage: (id)sender;
- (void) removeFile: (id)sender;
- (void) fontInfo: (id)sender;
- (void) openFontsFolder: (id)sender;
- (void) sampleChanged: (id)sender;

/* Info */
- (void) refreshInfo: (id)sender;
- (void) showFntHelp: (id)sender;
- (void) purge: (id)sender;

/* Console */
- (void) runCommand: (id)sender;
- (void) clearConsole: (id)sender;

/* Extras */
- (void) moo: (id)sender;
- (void) wak: (id)sender;
- (void) quak: (id)sender;
- (void) showAbout: (id)sender;
- (void) showMainWindow: (id)sender;
- (void) showConsole: (id)sender;
- (void) focusSearch: (id)sender;

@end
