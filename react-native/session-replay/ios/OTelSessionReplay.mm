#import <OTelSessionReplaySpec/OTelSessionReplaySpec.h>

/// Posts the notification replay reads the current screen name from, by name, so the app doesn't
/// need this pod to link the SessionReplay module.
@interface OTelSessionReplay : NSObject <NativeOTelSessionReplaySpec>
@end

@implementation OTelSessionReplay

RCT_EXPORT_MODULE()

- (void)setScreenName:(NSString *)name
{
  [[NSNotificationCenter defaultCenter] postNotificationName:@"ScreenTracker.ScreenChange" object:name];
}

- (std::shared_ptr<facebook::react::TurboModule>)getTurboModule:(const facebook::react::ObjCTurboModule::InitParams &)params
{
  return std::make_shared<facebook::react::NativeOTelSessionReplaySpecJSI>(params);
}

@end
