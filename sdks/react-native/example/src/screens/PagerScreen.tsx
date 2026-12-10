import React, { useRef, useState } from 'react';
import {
  FlatList,
  NativeScrollEvent,
  NativeSyntheticEvent,
  Pressable,
  StyleSheet,
  Text,
  View,
  useWindowDimensions,
} from 'react-native';
import { useNavigation } from '@react-navigation/native';
import { Tugboat } from '@tugboat-ai/react-native';
import { colors } from '../ui';

const pages = ['Find your fit', 'Save what you like', 'Check out fast', 'You are set'];

/**
 * An onboarding-style pager (BLE-783): a full-width horizontal `FlatList` with `pagingEnabled`,
 * mounted once its container has a height, with `Tugboat.CellRenderer`, a page indicator and a Next
 * button. A swipe on it is a `scroll` on the list, never a target-less `swipe`.
 */
export default function PagerScreen() {
  const { width } = useWindowDimensions();
  const nav = useNavigation();
  const [index, setIndex] = useState(0);
  // A horizontal FlatList does not stretch its items vertically: measure the page height.
  const [pageH, setPageH] = useState(0);
  const list = useRef<FlatList<string>>(null);
  const last = index >= pages.length - 1;

  const next = () => {
    if (last) return nav.goBack();
    list.current?.scrollToIndex({ index: index + 1, animated: true });
  };
  const onScroll = (ev: NativeSyntheticEvent<NativeScrollEvent>) => {
    const i = Math.round(ev.nativeEvent.contentOffset.x / width);
    if (i !== index) setIndex(i);
  };

  return (
    <View style={s.screen}>
      <View style={[s.glow, s.glowA]} />
      <View style={[s.glow, s.glowB]} />
      <View style={{ flex: 1 }} onLayout={ev => setPageH(ev.nativeEvent.layout.height)}>
        {pageH > 0 && (
          <FlatList
            testID="pager-list"
            ref={list}
            data={pages}
            keyExtractor={p => p}
            CellRendererComponent={Tugboat.CellRenderer}
            horizontal
            pagingEnabled
            showsHorizontalScrollIndicator={false}
            onScroll={onScroll}
            scrollEventThrottle={16}
            getItemLayout={(_, i) => ({ length: width, offset: width * i, index: i })}
            renderItem={({ item, index: i }) => (
              <View style={[s.page, { width, height: pageH }]}>
                <View style={s.visual}>
                  <Text style={s.visualText}>{i + 1}</Text>
                </View>
                <Text style={s.title}>{item}</Text>
              </View>
            )}
          />
        )}
      </View>
      <View style={s.footer}>
        <View style={s.dots}>
          {pages.map((p, i) => (
            <View key={p} style={[s.dot, i === index && s.dotOn]} />
          ))}
        </View>
        <Pressable testID="pager-next" accessibilityRole="button" style={s.cta} onPress={next}>
          <Text style={s.ctaText}>{last ? 'Done' : 'Next'}</Text>
        </Pressable>
      </View>
    </View>
  );
}

const s = StyleSheet.create({
  screen: { flex: 1, backgroundColor: colors.bg, overflow: 'hidden' },
  glow: { position: 'absolute', borderRadius: 999 },
  glowA: { width: 460, height: 460, backgroundColor: colors.primary, opacity: 0.15, top: -180, left: -120 },
  glowB: { width: 300, height: 300, backgroundColor: colors.primary, opacity: 0.08, bottom: 40, right: -120 },
  page: { paddingHorizontal: 18 },
  visual: { flex: 1, margin: 12, borderRadius: 24, backgroundColor: colors.primary, justifyContent: 'center', alignItems: 'center' },
  visualText: { color: '#fff', fontSize: 64, fontWeight: '800' },
  title: { color: colors.text, fontSize: 24, fontWeight: '800', textAlign: 'center', marginBottom: 12 },
  footer: { paddingHorizontal: 22, paddingBottom: 16, paddingTop: 12 },
  dots: { flexDirection: 'row', justifyContent: 'center', gap: 7, marginBottom: 16 },
  dot: { width: 7, height: 7, borderRadius: 4, backgroundColor: colors.border },
  dotOn: { width: 22, backgroundColor: colors.primary },
  cta: { alignItems: 'center', backgroundColor: colors.primary, borderRadius: 16, paddingVertical: 16 },
  ctaText: { color: '#fff', fontWeight: '800', fontSize: 16 },
});
