import type { ViewProps } from 'react-native';
import { codegenNativeComponent } from 'react-native';

export interface NativeProps extends ViewProps {
  // The id JavaScript expects this view under (`Tugboat.Sensitive` sets it). Native counts a view
  // as created once it has the id; an expected id without a view masks the React root view.
  markId?: string;
}

// A view of its own native class (never flattened) that marks itself sensitive
// (`tugboatSensitive()` on Android, `TugboatAdapters.markSensitive` on iOS): screenshots mask it and
// everything below it, each descendant at its own bounds.
export default codegenNativeComponent<NativeProps>('TugboatSensitiveView');
