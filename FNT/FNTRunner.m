#import "FNTRunner.h"

NSString * const FNTOutputKey  = @"output";
NSString * const FNTStatusKey  = @"status";
NSString * const FNTArgsKey    = @"args";
NSString * const FNTContextKey = @"context";

static NSString *decode(NSData *data)
{
  NSString *s = [[[NSString alloc] initWithData: data
                                       encoding: NSUTF8StringEncoding]
                  autorelease];
  if (s == nil)
    s = [[[NSString alloc] initWithData: data
                               encoding: NSISOLatin1StringEncoding]
          autorelease];
  return s ? s : @"";
}

/* ------------------------------------------------------------------ */
@interface FNTJob : NSObject
{
  NSTask *task;
  NSArray *args;
  NSMutableData *buffer;
  id target;
  SEL progressSel;
  SEL doneSel;
  id context;
}
- (id) initWithPath: (NSString *)path args: (NSArray *)a target: (id)t
           progress: (SEL)p done: (SEL)d context: (id)c;
- (void) start;
@end

@implementation FNTJob

- (id) initWithPath: (NSString *)path args: (NSArray *)a target: (id)t
           progress: (SEL)p done: (SEL)d context: (id)c
{
  if ((self = [super init]) != nil)
    {
      args = [a copy];
      target = [t retain];
      progressSel = p;
      doneSel = d;
      context = [c retain];
      buffer = [NSMutableData new];
      task = [NSTask new];
      [task setLaunchPath: path];
      [task setArguments: args];
    }
  return self;
}

- (void) dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver: self];
  [task release];
  [args release];
  [buffer release];
  [target release];
  [context release];
  [super dealloc];
}

- (void) finishWithStatus: (int)st
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setObject: [FNTRunner cleanText: decode(buffer)] forKey: FNTOutputKey];
  [d setObject: [NSNumber numberWithInt: st] forKey: FNTStatusKey];
  [d setObject: args forKey: FNTArgsKey];
  if (context)
    [d setObject: context forKey: FNTContextKey];
  if (target != nil && doneSel != NULL)
    [target performSelector: doneSel withObject: d];
  [self autorelease];
}

- (void) start
{
  NSPipe *pipe = [NSPipe pipe];
  NSFileHandle *fh = [pipe fileHandleForReading];

  [task setStandardOutput: pipe];
  [task setStandardError: pipe];
  [task setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
  [[NSNotificationCenter defaultCenter]
    addObserver: self
       selector: @selector(readChunk:)
           name: NSFileHandleReadCompletionNotification
         object: fh];
  [self retain];   /* balanced in finishWithStatus: */
  NS_DURING
    {
      [task launch];
      [fh readInBackgroundAndNotify];
    }
  NS_HANDLER
    {
      NSString *msg = [NSString stringWithFormat: @"Unable to launch %@: %@\n",
                                [task launchPath], [localException reason]];
      [[NSNotificationCenter defaultCenter] removeObserver: self];
      [buffer appendData: [msg dataUsingEncoding: NSUTF8StringEncoding]];
      if (target != nil && progressSel != NULL)
        [target performSelector: progressSel withObject: msg];
      [self finishWithStatus: -1];
    }
  NS_ENDHANDLER
}

- (void) readChunk: (NSNotification *)n
{
  NSFileHandle *fh = [n object];
  NSData *data = [[n userInfo] objectForKey: NSFileHandleNotificationDataItem];

  if ([data length] == 0)
    {
      [[NSNotificationCenter defaultCenter] removeObserver: self];
      [task waitUntilExit];
      [self finishWithStatus: [task terminationStatus]];
      return;
    }
  [buffer appendData: data];
  if (target != nil && progressSel != NULL)
    [target performSelector: progressSel
                 withObject: [FNTRunner cleanText: decode(data)]];
  [fh readInBackgroundAndNotify];
}

@end

/* ------------------------------------------------------------------ */
@implementation FNTRunner

+ (NSString *) findTool: (NSString *)name
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *pathEnv = [[[NSProcessInfo processInfo] environment]
                        objectForKey: @"PATH"];
  NSMutableArray *dirs = [NSMutableArray array];
  NSEnumerator *e;
  NSString *dir;

  if (pathEnv != nil)
    [dirs addObjectsFromArray: [pathEnv componentsSeparatedByString: @":"]];
  [dirs addObjectsFromArray: [NSArray arrayWithObjects:
    @"/usr/local/bin", @"/usr/bin", @"/bin", @"/usr/games",
    [NSHomeDirectory() stringByAppendingPathComponent: @"bin"],
    [NSHomeDirectory() stringByAppendingPathComponent: @".local/bin"], nil]];
  e = [dirs objectEnumerator];
  while ((dir = [e nextObject]) != nil)
    {
      NSString *p;
      if ([dir length] == 0)
        continue;
      p = [dir stringByAppendingPathComponent: name];
      if ([fm isExecutableFileAtPath: p])
        return p;
    }
  return nil;
}

+ (NSString *) fntPath
{
  NSString *p = [[NSUserDefaults standardUserDefaults]
                  stringForKey: @"FNTPath"];
  if (p != nil && [[NSFileManager defaultManager] isExecutableFileAtPath: p])
    return p;
  p = [self findTool: @"fnt"];
  return p;
}

+ (NSString *) cleanText: (NSString *)s
{
  NSUInteger len = [s length], i = 0;
  unichar *in, *out;
  NSUInteger o = 0;
  NSString *result;

  if (len == 0)
    return @"";
  in = malloc(len * sizeof(unichar));
  out = malloc(len * sizeof(unichar));
  [s getCharacters: in];
  while (i < len)
    {
      unichar c = in[i];
      if (c == 0x1b)
        {
          i++;
          if (i < len && in[i] == '[')
            {
              i++;
              while (i < len && !(in[i] >= 0x40 && in[i] <= 0x7e))
                i++;
              i++;
            }
          else if (i < len && in[i] == ']')
            {
              /* OSC: until BEL or ESC \ */
              while (i < len && in[i] != 0x07 && in[i] != 0x1b)
                i++;
              i++;
            }
          else
            i++;
          continue;
        }
      if (c == '\r' || c == '\v')
        {
          i++;
          continue;
        }
      out[o++] = c;
      i++;
    }
  result = [NSString stringWithCharacters: out length: o];
  free(in);
  free(out);
  return result;
}

+ (void) runTool: (NSString *)path
            args: (NSArray *)args
          target: (id)target
        progress: (SEL)progressSel
            done: (SEL)doneSel
         context: (id)context
{
  FNTJob *job = [[FNTJob alloc] initWithPath: path args: args target: target
                                    progress: progressSel done: doneSel
                                     context: context];
  [job start];
  [job release];
}

+ (void) runFnt: (NSArray *)args
         target: (id)target
       progress: (SEL)progressSel
           done: (SEL)doneSel
        context: (id)context
{
  NSString *p = [self fntPath];
  [self runTool: (p ? p : @"fnt") args: args target: target
       progress: progressSel done: doneSel context: context];
}

+ (NSString *) runToolSync: (NSString *)path
                      args: (NSArray *)args
                    status: (int *)status
{
  NSTask *task = [[NSTask new] autorelease];
  NSPipe *pipe = [NSPipe pipe];
  NSData *data;

  if (path == nil)
    {
      if (status) *status = -1;
      return @"";
    }
  [task setLaunchPath: path];
  [task setArguments: args];
  [task setStandardOutput: pipe];
  [task setStandardError: pipe];
  [task setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
  NS_HANDLER
    {
      if (status) *status = -1;
      return [localException reason];
    }
  NS_ENDHANDLER
  data = [[pipe fileHandleForReading] readDataToEndOfFile];
  [task waitUntilExit];
  if (status)
    *status = [task terminationStatus];
  return [self cleanText: decode(data)];
}

@end
