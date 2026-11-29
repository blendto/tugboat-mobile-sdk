import React, { useState } from 'react';
import { Pressable, Text, View } from 'react-native';
import { FlashList } from '@shopify/flash-list';
import { Tugboat } from '@tugboat-ai/react-native';
import { colors, s } from '../ui';

// BLE-744: a FlashList recycles its cells, so a row view is reused for another data index after a
// scroll. `Tugboat.CellRenderer` gets the cell's current `index` on every render and passes it on, so
// the `[item:N]` hint follows the recycled cell. The two taps below must read `[item:N]` of the row
// they are on, however far the list has scrolled.
const DATA = Array.from({ length: 200 }, (_, i) => ({ id: `flash-${i}`, title: `Flash row ${i}` }));

export default function FlashListScreen() {
  const [liked, setLiked] = useState<Set<string>>(new Set());
  return (
    <View style={s.page} testID="flash-screen">
      <FlashList
        testID="flash-list"
        CellRendererComponent={Tugboat.CellRenderer}
        data={DATA}
        keyExtractor={r => r.id}
        extraData={liked}
        renderItem={({ item }) => (
          <View style={{ backgroundColor: colors.card, marginHorizontal: 12, marginBottom: 8, borderRadius: 12, paddingHorizontal: 12, flexDirection: 'row', alignItems: 'center', height: 64 }}>
            <Pressable testID={`flash-open-${item.id}`} style={{ flex: 1 }} onPress={() => {}}>
              <Text style={s.rowTitle}>{item.title}</Text>
            </Pressable>
            <Pressable
              testID={`flash-like-${item.id}`}
              accessibilityRole="button"
              hitSlop={8}
              onPress={() =>
                setLiked(prev => {
                  const next = new Set(prev);
                  if (next.has(item.id)) {
                    next.delete(item.id);
                  } else {
                    next.add(item.id);
                  }
                  return next;
                })
              }>
              <Text style={s.body}>{liked.has(item.id) ? 'Liked' : 'Like'}</Text>
            </Pressable>
          </View>
        )}
      />
    </View>
  );
}
