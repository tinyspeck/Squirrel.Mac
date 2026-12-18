// lsprobe <bundle-id> [target-url] — print what Launch Services and the kernel say about
// running instances, the way ShipIt's SQRLTerminationListener filter sees them.
#import <AppKit/AppKit.h>
#import <Security/AuthSession.h>
#import <libproc.h>
#import <unistd.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *bid = argc > 1 ? @(argv[1]) : @"com.slack.squirrelpidtest";
    NSURL *target = argc > 2 ? [NSURL URLWithString:@(argv[2])] : nil;
    SecuritySessionId sid = 0; SessionAttributeBits bits = 0;
    SessionGetInfo(callerSecuritySession, &sid, &bits);
    printf("probe uid=%d euid=%d pid=%d securitySession=%u attrs=0x%x\n", getuid(), geteuid(), getpid(), (unsigned)sid, (unsigned)bits);
    NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
    printf("LS instances of %s: %lu\n", bid.UTF8String, (unsigned long)apps.count);
    for (NSRunningApplication *a in apps) {
      char p[PROC_PIDPATHINFO_MAXSIZE] = {0}; proc_pidpath(a.processIdentifier, p, sizeof p);
      NSURL *std = a.bundleURL.URLByStandardizingPath;
      printf("  pid=%d bundleURL=%s\n     standardized=%s\n     exeURL=%s\n     proc_pidpath=%s\n", a.processIdentifier,
             a.bundleURL.absoluteString.UTF8String, std.absoluteString.UTF8String, a.executableURL.absoluteString.UTF8String, p);
      if (target) printf("     matches target %s: %s\n", target.absoluteString.UTF8String, [std isEqual:target] ? "YES" : "NO");
    }
    printf("all LS apps visible: %lu\n", (unsigned long)NSWorkspace.sharedWorkspace.runningApplications.count);
  }
  return 0;
}
