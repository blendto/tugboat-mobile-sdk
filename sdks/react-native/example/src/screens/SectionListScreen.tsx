import React, { useState } from 'react';
import { Pressable, SectionList, Text, View } from 'react-native';
import { Tugboat } from '@tugboat-ai/react-native';
import { colors, s } from '../ui';

// BLE-744: SectionList is a VirtualizedList. `Tugboat.CellRenderer` is given the flat index, which
// counts the section headers, so `[item:N]` is the row's position in that flat list.
const SECTIONS = Array.from({ length: 8 }, (_, g) => ({
  title: `Section ${String.fromCharCode(65 + g)}`,
  data: Array.from({ length: 10 }, (_, i) => `Section ${String.fromCharCode(65 + g)} row ${i}`),
}));

export default function SectionListScreen() {
  const [liked, setLiked] = useState<Set<string>>(new Set());
  return (
    <View style={s.page} testID="sections-screen">
      <SectionList
        testID="sections-list"
        CellRendererComponent={Tugboat.CellRenderer}
        sections={SECTIONS}
        keyExtractor={r => r}
        extraData={liked}
        stickySectionHeadersEnabled={false}
        renderSectionHeader={({ section }) => (
          <Text style={[s.h1, { padding: 12, backgroundColor: colors.bg }]}>{section.title}</Text>
        )}
        renderItem={({ item }) => (
          <View style={{ backgroundColor: colors.card, marginHorizontal: 12, marginBottom: 8, borderRadius: 12, paddingHorizontal: 12, flexDirection: 'row', alignItems: 'center', height: 64 }}>
            <Pressable testID={`sections-open-${item}`} style={{ flex: 1 }} onPress={() => {}}>
              <Text style={s.rowTitle}>{item}</Text>
            </Pressable>
            <Pressable
              testID={`sections-like-${item}`}
              accessibilityRole="button"
              hitSlop={8}
              onPress={() =>
                setLiked(prev => {
                  const next = new Set(prev);
                  if (next.has(item)) {
                    next.delete(item);
                  } else {
                    next.add(item);
                  }
                  return next;
                })
              }>
              <Text style={s.body}>{liked.has(item) ? 'Liked' : 'Like'}</Text>
            </Pressable>
          </View>
        )}
      />
    </View>
  );
}
