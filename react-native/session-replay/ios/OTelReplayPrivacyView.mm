#import <React/RCTViewComponentView.h>
#import <react/renderer/components/OTelSessionReplaySpec/ComponentDescriptors.h>
#import <react/renderer/components/OTelSessionReplaySpec/Props.h>
#import <react/renderer/components/OTelSessionReplaySpec/RCTComponentViewHelpers.h>

using namespace facebook::react;

/// Sets replay's privacy override on itself by key, so the app doesn't need this pod to link the
/// SessionReplay module, and does nothing when the app runs without it.
@interface OTelReplayPrivacyView : RCTViewComponentView
@end

static NSString *const OTelReplayPrivacyKey = @"sessionReplayPrivacyValue";

@implementation OTelReplayPrivacyView

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  return concreteComponentDescriptorProvider<OTelReplayPrivacyViewComponentDescriptor>();
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    static const auto defaultProps = std::make_shared<const OTelReplayPrivacyViewProps>();
    _props = defaultProps;
  }
  return self;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps
{
  const auto &newProps = *std::static_pointer_cast<const OTelReplayPrivacyViewProps>(props);
  [self setReplayPrivacy:newProps.mode.empty() ? nil : [NSString stringWithUTF8String:newProps.mode.c_str()]];
  [super updateProps:props oldProps:oldProps];
}

- (void)prepareForRecycle
{
  [super prepareForRecycle];
  [self setReplayPrivacy:nil];
}

- (void)setReplayPrivacy:(NSString *)mode
{
  if ([self respondsToSelector:NSSelectorFromString(@"setSessionReplayPrivacyValue:")]) {
    [self setValue:mode forKey:OTelReplayPrivacyKey];
  }
}

@end
