import React from 'react';
import { Image, Text, TextInput, View } from 'react-native';
import NativeTugboat from '@tugboat-ai/react-native/src/NativeTugboat';
import { Sensitive } from '../tugboat';
import { Button } from '../ui';

/**
 * The mask level lab (BLE-780): one screen, every element a saturated colour of its own, so the pixels of
 * the captured frame say which ones the `maskLevel` hid. `tools/maskdrive.py --level <level>` drives it
 * on a device and checks the frame against the level.
 *
 * Text, an image, a plain input, a secure input, an email input and a phone input are what the levels decide
 * about. The sensitive mark masks at every level. CYAN and YELLOW are plain controls outside any mask: if one
 * is missing the frame was masked whole, which would be a false pass.
 */
export const LAB_COLOURS = {
  cyan: '#00FFFF',
  yellow: '#FFFF00',
  text: '#FF0000',
  image: '#00FF00',
  plain: '#0000FF',
  secure: '#FF8000',
  email: '#8000FF',
  phone: '#80FF00',
  mark: '#FF00FF',
} as const;

// A 16 x 16 solid #00FF00 PNG.
const GREEN_PNG =
  'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFUlEQVR4nGNg+M9AGhrVMKph+GoAAJHq/wEkpOWMAAAAAElFTkSuQmCC';
const ROW = { height: 44, marginBottom: 8 } as const;

export default function MaskLevelLabScreen() {
  return (
    <View style={{ flex: 1, backgroundColor: '#fff', paddingTop: 12, paddingHorizontal: 16 }}>
      <View testID="level-control-cyan" style={{ ...ROW, backgroundColor: LAB_COLOURS.cyan }} />
      <Text testID="level-text" style={{ ...ROW, backgroundColor: LAB_COLOURS.text }}>
        Account balance
      </Text>
      <Image testID="level-image" source={{ uri: GREEN_PNG }} style={ROW} resizeMode="stretch" />
      <TextInput testID="level-plain" defaultValue="plain" style={{ ...ROW, backgroundColor: LAB_COLOURS.plain }} />
      <TextInput
        testID="level-secure"
        defaultValue="secret"
        secureTextEntry
        style={{ ...ROW, backgroundColor: LAB_COLOURS.secure }}
      />
      <TextInput
        testID="level-email"
        defaultValue="a@b.co"
        keyboardType="email-address"
        style={{ ...ROW, backgroundColor: LAB_COLOURS.email }}
      />
      <TextInput
        testID="level-phone"
        defaultValue="5551234"
        keyboardType="phone-pad"
        style={{ ...ROW, backgroundColor: LAB_COLOURS.phone }}
      />
      <Sensitive style={ROW}>
        <View testID="level-mark" style={{ height: 44, backgroundColor: LAB_COLOURS.mark }} />
      </Sensitive>
      <View testID="level-control-yellow" style={{ ...ROW, backgroundColor: LAB_COLOURS.yellow }} />
      <View style={{ flexDirection: 'row', gap: 8 }}>
        <Button testID="level-expect" label="Expect missing mark" onPress={() => NativeTugboat?.expectMask('lab-missing-mark')} />
        <Button testID="level-release" label="Release missing mark" onPress={() => NativeTugboat?.releaseMask('lab-missing-mark')} />
      </View>
    </View>
  );
}
