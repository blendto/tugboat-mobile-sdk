#import <React/RCTBridgeModule.h>
#import <TugboatSpec/TugboatSpec.h>

#if __has_include(<TugboatReactNative/TugboatReactNative-Swift.h>)
#import <TugboatReactNative/TugboatReactNative-Swift.h>
#else
#import "TugboatReactNative-Swift.h"
#endif

// Each method is one call to the same-named `Tugboat` function in the Swift
// host, through `TugboatRN`. Nothing here throws into the app.
@interface TugboatModule : NSObject <NativeTugboatSpec>
@end

@implementation TugboatModule

RCT_EXPORT_MODULE(Tugboat)

- (void)start:(NSDictionary *)config
{
  [TugboatRN start:config ?: @{} owner:self];
}

- (void)activate:(NSString *)activationRequestId
{
  [TugboatRN activate:activationRequestId];
}

- (void)deactivate
{
  [TugboatRN deactivate];
}

- (void)stop
{
  [TugboatRN stop];
}

- (void)reportNavigation:(NSString *)facts seeds:(NSString *)seeds focusedRoute:(NSString *)focusedRoute
{
  [TugboatRN reportNavigation:facts seeds:seeds focusedRoute:focusedRoute];
}

- (void)setUserId:(NSString *)userId
{
  [TugboatRN setUserId:userId];
}

- (void)setTraits:(NSDictionary *)traits
{
  [TugboatRN setTraits:traits ?: @{}];
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:
    (const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeTugboatSpecJSI>(params);
}

@end
