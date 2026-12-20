#import "Shared.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <unistd.h>

BOOL ExternalPower(void) {
    CFTypeRef snap = IOPSCopyPowerSourcesInfo();
    if (!snap) return NO;
    CFStringRef source = IOPSGetProvidingPowerSourceType(snap);
    BOOL ac = source && CFEqual(source, CFSTR(kIOPSACPowerValue));
    CFRelease(snap);
    return ac;
}
NSNumber *PowerFlag(NSString *name) {
    io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return nil;
    id value = CFBridgingRelease(IORegistryEntryCreateCFProperty(root, (__bridge CFStringRef)name,
                                                               kCFAllocatorDefault, 0));
    IOObjectRelease(root);
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

#import <Security/Security.h>

// Bind both ends of the XPC channel to the designated requirements of this build.
// For this local, ad-hoc signed build those requirements pin the actual code hashes.
BOOL RequirePeer(xpc_connection_t connection, NSString *path) {
    SecStaticCodeRef code = NULL;
    SecRequirementRef req = NULL;
    CFStringRef reqString = NULL;
    NSURL *url = [NSURL fileURLWithPath:path];
    BOOL ok = SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code)==errSecSuccess &&
              SecCodeCopyDesignatedRequirement(code,kSecCSDefaultFlags,&req)==errSecSuccess &&
              SecRequirementCopyString(req,kSecCSDefaultFlags,&reqString)==errSecSuccess &&
              xpc_connection_set_peer_code_signing_requirement(connection, [(__bridge NSString *)reqString UTF8String])==0;
    if (reqString) CFRelease(reqString);
    if (req) CFRelease(req);
    if (code) CFRelease(code);
    return ok;
}
