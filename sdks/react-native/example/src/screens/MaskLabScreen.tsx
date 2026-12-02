import React, { useState } from 'react';
import { Modal, ScrollView, Text, View } from 'react-native';
import { useNavigation } from '@react-navigation/native';
import type { NativeStackNavigationProp } from '@react-navigation/native-stack';
import { createBottomTabNavigator } from '@react-navigation/bottom-tabs';
import NativeTugboat from '@tugboat-ai/react-native/src/NativeTugboat';
import type { RootStackParams } from '../../App';
import { Sensitive } from '../tugboat';
import { Button } from '../ui';

/**
 * The mask lab (BLE-644). Every sensitive region is a plain, saturated MAGENTA view: only a mask hides
 * it (it is neither text nor an image). Every control is a plain CYAN (or YELLOW) view that must stay
 * visible: it proves the frame was not simply masked whole. `tools/maskdrive.py` drives these screens
 * on a device and checks the captured frames' pixels.
 */
export const MAGENTA = '#FF00FF';
export const CYAN = '#00FFFF';
export const YELLOW = '#FFFF00';

/** `Sensitive` when [wrap], else a plain `View`: the unmasked control run shows the check can see magenta. */
function Mark({ wrap, style, children }: { wrap: boolean; style?: object; children?: React.ReactNode }) {
  return wrap ? <Sensitive style={style}>{children}</Sensitive> : <View style={style}>{children}</View>;
}

export function Blocks({ wrap, control = CYAN }: { wrap: boolean; control?: string }) {
  return (
    <View>
      <View testID="lab-control" style={{ height: 36, backgroundColor: control, marginBottom: 8 }} />
      {/* Overflowing children: the sensitive view is 30 high; its magenta child is drawn far below it. */}
      <Mark wrap={wrap} style={{ height: 30 }}>
        <View testID="lab-overflow-child" style={{ position: 'absolute', top: 20, left: 0, width: 240, height: 90, backgroundColor: MAGENTA }} />
      </Mark>
    </View>
  );
}

export default function MaskLabScreen() {
  const nav = useNavigation<NativeStackNavigationProp<RootStackParams>>();
  const [wrap, setWrap] = useState(true);
  const [modal, setModal] = useState(false);
  return (
    <View style={{ flex: 1, backgroundColor: '#fff', padding: 12 }}>
      <Text>Mask lab</Text>
      <Blocks wrap={wrap} />
      {/* A clipped list row: the row is taller than the viewport, which clips it. */}
      <View style={{ height: 100, marginTop: 130, overflow: 'hidden' }}>
        <ScrollView testID="lab-list" nestedScrollEnabled>
          <Mark wrap={wrap} style={{ height: 220 }}>
            <View testID="lab-row" style={{ height: 220, backgroundColor: MAGENTA }} />
          </Mark>
        </ScrollView>
      </View>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 12 }}>
        <Button testID="lab-push" label="Push screen" onPress={() => nav.navigate('MaskLabPush')} />
        <Button testID="lab-cover" label="Cover screen" onPress={() => nav.navigate('MaskLabCover')} />
        <Button testID="lab-tabs" label="Lab tabs" onPress={() => nav.navigate('MaskLabTabs')} />
        <Button testID="lab-unwrap" label={wrap ? 'Unwrap marks' : 'Wrap marks'} onPress={() => setWrap(!wrap)} />
        <Button testID="lab-expect" label="Expect missing mark" onPress={() => NativeTugboat?.expectMask('lab-missing-mark')} />
        <Button testID="lab-release" label="Release missing mark" onPress={() => NativeTugboat?.releaseMask('lab-missing-mark')} />
        <Button testID="lab-modal" label="Open Modal" onPress={() => setModal(true)} />
        <Button testID="lab-level" label="Level lab" onPress={() => nav.navigate('MaskLevelLab')} />
      </View>
      {/* A React Native Modal: on iOS UIKit presents it in the same window, outside the React root view. Its
          magenta view has no mark of its own (a mark does not follow a Modal): only the fail-closed path
          (a missing mark, an unverified version) masks it. */}
      <Modal visible={modal} animationType="none" onRequestClose={() => setModal(false)}>
        <View style={{ flex: 1, backgroundColor: '#fff', padding: 12, paddingTop: 60 }}>
          <Text>Lab modal</Text>
          <View testID="lab-modal-control" style={{ height: 36, backgroundColor: CYAN, marginBottom: 8 }} />
          <View testID="lab-modal-magenta" style={{ height: 90, backgroundColor: MAGENTA, marginBottom: 8 }} />
          <Button testID="lab-modal-close" label="Close Modal" onPress={() => setModal(false)} />
        </View>
      </Modal>
    </View>
  );
}

/** A native-stack push: a screen with its own sensitive region over a plain control. */
export function MaskLabPushScreen() {
  return (
    <View style={{ flex: 1, backgroundColor: '#fff', padding: 12 }}>
      <Text>Pushed screen</Text>
      <Blocks wrap />
    </View>
  );
}

/** A transparent modal: the lab screen beneath stays painted in the top half of the frame. */
export function MaskLabCoverScreen() {
  const nav = useNavigation<NativeStackNavigationProp<RootStackParams>>();
  return (
    <View style={{ flex: 1, justifyContent: 'flex-end', backgroundColor: 'transparent' }}>
      <View style={{ height: '55%', backgroundColor: '#fff', padding: 12 }}>
        <Text>Covering screen</Text>
        <Button testID="lab-cover-close" label="Close cover" onPress={() => nav.goBack()} />
      </View>
    </View>
  );
}

const Tab = createBottomTabNavigator();

function TabA() {
  return (
    <View style={{ flex: 1, backgroundColor: '#fff', padding: 12 }}>
      <Text>Lab tab A</Text>
      <Blocks wrap />
    </View>
  );
}

function TabB() {
  return (
    <View style={{ flex: 1, backgroundColor: '#fff', padding: 12 }}>
      <Text>Lab tab B</Text>
      <View testID="lab-control-b" style={{ height: 36, backgroundColor: YELLOW, marginBottom: 8 }} />
      <Button testID="lab-tab-b-action" label="Tab B action" onPress={() => {}} />
    </View>
  );
}

/** An inactive tab: tab A is mounted (`lazy: false`) and sensitive, and not on screen once tab B is. */
export function MaskLabTabsScreen() {
  return (
    <Tab.Navigator screenOptions={{ headerShown: false, lazy: false }}>
      <Tab.Screen name="Lab A" component={TabA} />
      <Tab.Screen name="Lab B" component={TabB} />
    </Tab.Navigator>
  );
}
