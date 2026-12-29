/* FNTRunner - runs fnt(1) and helper tools asynchronously. */
#import <Foundation/Foundation.h>

extern NSString * const FNTOutputKey;   /* NSString, stdout+stderr (ANSI stripped) */
extern NSString * const FNTStatusKey;   /* NSNumber, exit status                   */
extern NSString * const FNTArgsKey;     /* NSArray, arguments                      */
extern NSString * const FNTContextKey;  /* caller supplied context                 */

@interface FNTRunner : NSObject

/* Location of the fnt script (user default "FNTPath" overrides). */
+ (NSString *) fntPath;
+ (NSString *) findTool: (NSString *)name;

/* Strips ANSI escape sequences and carriage returns. */
+ (NSString *) cleanText: (NSString *)s;

/* Runs `fnt args...`. While running, [target performSelector: progressSel
   withObject: chunk] is sent for each chunk of output (if progressSel is
   non-NULL); at the end [target performSelector: doneSel withObject: dict].
   target may be nil (fire and forget). */
+ (void) runFnt: (NSArray *)args
         target: (id)target
       progress: (SEL)progressSel
           done: (SEL)doneSel
        context: (id)context;

+ (void) runTool: (NSString *)path
            args: (NSArray *)args
          target: (id)target
        progress: (SEL)progressSel
            done: (SEL)doneSel
         context: (id)context;

/* Synchronous; returns combined output. */
+ (NSString *) runToolSync: (NSString *)path
                      args: (NSArray *)args
                    status: (int *)status;

@end
