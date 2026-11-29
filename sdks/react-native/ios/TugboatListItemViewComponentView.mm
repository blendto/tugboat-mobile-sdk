#import <React/RCTViewComponentView.h>

#import <react/renderer/components/TugboatSpec/ComponentDescriptors.h>
#import <react/renderer/components/TugboatSpec/Props.h>

#if __has_include(<TugboatReactNative/TugboatReactNative-Swift.h>)
#import <TugboatReactNative/TugboatReactNative-Swift.h>
#else
#import "TugboatReactNative-Swift.h"
#endif

using namespace facebook::react;

// `<Tugboat.ListItem index>`: a plain view that carries a list row's data index. The Swift host reads
// it into the path as `[item:<index>]` (`TugboatAdapters.setListItemIndex`); below 0 is no hint.
@interface TugboatListItemViewComponentView : RCTViewComponentView
@end

@implementation TugboatListItemViewComponentView

+ (ComponentDescriptorProvider)componentDescriptorProvider
{
  return concreteComponentDescriptorProvider<TugboatListItemViewComponentDescriptor>();
}

- (instancetype)initWithFrame:(CGRect)frame
{
  if (self = [super initWithFrame:frame]) {
    static const auto defaultProps = std::make_shared<const TugboatListItemViewProps>();
    _props = defaultProps;
  }
  return self;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps
{
  const auto &newProps = static_cast<const TugboatListItemViewProps &>(*props);
  if (!oldProps || newProps.index != static_cast<const TugboatListItemViewProps &>(*oldProps).index) {
    [TugboatRN setListItemIndex:newProps.index onView:self];
  }
  [super updateProps:props oldProps:oldProps];
}

- (void)prepareForRecycle
{
  [TugboatRN setListItemIndex:-1 onView:self];
  [super prepareForRecycle];
}

@end

Class<RCTComponentViewProtocol> TugboatListItemViewCls(void)
{
  return TugboatListItemViewComponentView.class;
}
