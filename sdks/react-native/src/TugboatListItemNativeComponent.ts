import type { ViewProps } from 'react-native';
import { codegenNativeComponent } from 'react-native';
import type { Int32, WithDefault } from 'react-native/Libraries/Types/CodegenTypes';

export interface NativeProps extends ViewProps {
  /** The row's data index. Below 0 (the default): no index, so no `[item:N]` segment. */
  index?: WithDefault<Int32, -1>;
}

// A plain view that carries a list row's data index: the Android and iOS hosts read it into the
// path as `[item:N]` (`TugboatAdapters.setListItemIndex`). The native view is never flattened.
export default codegenNativeComponent<NativeProps>('TugboatListItemView');
