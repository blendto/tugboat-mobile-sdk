import React, { useState } from 'react';
import { Text, TextInput, View } from 'react-native';

/**
 * The text input lab (BLE-686). Taps and focus on a `TextInput` come from the native view (role token
 * `TextInput`, `focus {kind}` facts), and a text input is masked as text, a secure one included. Each
 * input is a saturated MAGENTA box: only a mask hides it, so magenta in a captured frame means the input
 * was not masked. The YELLOW bar is a plain control that must stay visible (the frame was not masked whole).
 * No `<Tugboat.Sensitive>` wraps anything here: the masks are the SDK's own. `tools/inputcheck.py` drives it.
 */
export const MAGENTA = '#FF00FF';
export const YELLOW = '#FFFF00';

export default function TextInputLabScreen() {
  const [plain, setPlain] = useState('');
  const [secret, setSecret] = useState('');
  const box = { height: 48, backgroundColor: MAGENTA, color: '#000', paddingHorizontal: 8, marginBottom: 12 };
  return (
    <View testID="input-lab-screen" style={{ flex: 1, backgroundColor: '#fff', padding: 12 }}>
      <Text>Text input lab</Text>
      <View testID="input-lab-control" style={{ height: 36, backgroundColor: YELLOW, marginVertical: 8 }} />
      <TextInput testID="input-lab-plain" value={plain} onChangeText={setPlain} placeholder="Plain input" style={box} />
      <TextInput
        testID="input-lab-secure"
        value={secret}
        onChangeText={setSecret}
        placeholder="Secure input"
        secureTextEntry
        style={box}
      />
    </View>
  );
}
