#import <React/RCTViewComponentView.h>

#import <react/renderer/components/TugboatSpec/ComponentDescriptors.h>
#import <react/renderer/components/TugboatSpec/Props.h>

#if __has_include(<TugboatReactNative/TugboatReactNative-Swift.h>)
#import <TugboatReactNative/TugboatReactNative-Swift.h>
#else
#import "TugboatReactNative-Swift.h"
#endif

using namespace facebook::react;

// `<Tugboat.Sensitive>`: a plain view the Swift host masks with its whole
// subtree in every screenshot (`TugboatAdapters.markSensitive`). Its `markId`
// tells the mask registry that the native view for a mark JavaScript expects
// exists; the registry never holds the view strongly.
@interface TugboatSensitiveViewComponentView : RCTViewComponentView
@end

@implementation TugboatSensitiveViewComponentView {
  NSString *_markId;
}

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  return concreteComponentDescriptorProvider<TugboatSensitiveViewComponentDescriptor>();
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    static const auto defaultProps = std::make_shared<const TugboatSensitiveViewProps>();
    _props = defaultProps;
    [TugboatRN markSensitive:self];
  }
  return self;
}

- (void)updateProps:(Props::Shared const &)props oldProps:(Props::Shared const &)oldProps
{
  const auto &newProps = *std::static_pointer_cast<TugboatSensitiveViewProps const>(props);
  NSString *markId = newProps.markId.empty() ? nil : [NSString stringWithUTF8String:newProps.markId.c_str()];
  if (![markId isEqualToString:_markId]) {
    [self dropMark];
    _markId = markId;
    if (markId != nil) {
      [TugboatRN markCreated:markId view:self];
    }
  }
  [super updateProps:props oldProps:oldProps];
}

- (void)prepareForRecycle
{
  [self dropMark];
  [super prepareForRecycle];
}

- (void)dealloc
{
  [self dropMark];
}

- (void)dropMark
{
  NSString *markId = _markId;
  _markId = nil;
  if (markId != nil) {
    [TugboatRN markDropped:markId];
  }
}

@end

Class<RCTComponentViewProtocol> TugboatSensitiveViewCls(void)
{
  return TugboatSensitiveViewComponentView.class;
}
