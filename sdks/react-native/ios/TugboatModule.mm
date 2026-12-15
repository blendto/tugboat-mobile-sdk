#import <React/RCTBridgeModule.h>
#import <React/RCTVersion.h>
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
  // The mask rules are verified on one React Native minor; the version is read here, before `start`
  // installs them.
  [TugboatRN setReactNativeVersion:RCTGetReactNativeVersion()];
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

- (void)reportNavigation:(NSString *)facts
                   seeds:(NSString *)seeds
            focusedRoute:(NSString *)focusedRoute
              routePaths:(NSString *)routePaths
{
  [TugboatRN reportNavigation:facts seeds:seeds focusedRoute:focusedRoute routePaths:routePaths];
}

// `<Tugboat.Sensitive>` says a mark exists or is gone; native reads the rectangles itself. Any thread.
- (void)expectMask:(NSString *)id
{
  [TugboatRN expectMask:id];
}

- (void)releaseMask:(NSString *)id
{
  [TugboatRN releaseMask:id];
}

// Expo's `fetch` (a JavaScript wrapper): a call began, and how it ended. Any thread.
- (void)beginFetchCall:(NSString *)id method:(NSString *)method url:(NSString *)url
{
  [TugboatRN beginFetchCall:id method:method url:url];
}

- (void)endFetchCall:(NSString *)id outcome:(NSString *)outcome statusCode:(double)statusCode
{
  [TugboatRN endFetchCall:id outcome:outcome statusCode:(NSInteger)statusCode];
}

// The process-wide sink counters; resolves once, never rejects.
- (void)health:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject
{
  [TugboatRN health:^(NSDictionary *health) {
    resolve(health);
  }];
}

// An error from its parts (`src/errorTracking.ts`). Synchronous, on the JavaScript thread: a fatal error
// is on disk before React Native's own handler runs.
- (NSNumber *)captureException:(NSDictionary *)input
{
  return @([TugboatRN captureException:input ?: @{}]);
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
