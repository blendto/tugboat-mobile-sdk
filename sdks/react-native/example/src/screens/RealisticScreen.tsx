import React, { useState } from 'react';
import {
  FlatList,
  Image,
  Modal,
  Pressable,
  Text,
  TouchableHighlight,
  TouchableOpacity,
  TouchableWithoutFeedback,
  View,
} from 'react-native';
import { Tugboat } from '@tugboat-ai/react-native';
import { colors, s } from '../ui';

// BLE-726 measurement screen: the controls a typical app has, written the way
// apps write them, with no testID anywhere (the sample app's other screens
// carry testIDs; this one never does).

const ITEMS = Array.from({ length: 40 }, (_, i) => ({ id: String(i), title: `Item ${i}` }));
const TABS = ['Popular', 'New', 'Saved'];

export default function RealisticScreen() {
  const [tab, setTab] = useState(0);
  const [count, setCount] = useState(0);
  const [banner, setBanner] = useState(false);
  const [modal, setModal] = useState(false);
  const [liked, setLiked] = useState(false);

  return (
    <View style={{ flex: 1, backgroundColor: colors.bg }}>
      {/* header row: icon-only buttons */}
      <View style={{ flexDirection: 'row', padding: 12, alignItems: 'center', gap: 12 }}>
        <TouchableOpacity onPress={() => setCount(c => c + 1)} style={{ padding: 8 }}>
          <Text style={s.h1}>＋</Text>
        </TouchableOpacity>
        <Text style={s.body}>Count {count}</Text>
        <TouchableHighlight onPress={() => setBanner(b => !b)} style={{ padding: 8, backgroundColor: '#ddd' }}>
          <Text style={s.body}>Banner</Text>
        </TouchableHighlight>
        <TouchableWithoutFeedback onPress={() => setLiked(l => !l)}>
          <View style={{ padding: 8 }}>
            <Text style={s.h1}>{liked ? '♥' : '♡'}</Text>
          </View>
        </TouchableWithoutFeedback>
        <Pressable onPress={() => setModal(true)} style={{ padding: 8 }}>
          <Text style={s.body}>Menu</Text>
        </Pressable>
      </View>

      {/* a conditional banner above the tabs: re-render shifts siblings */}
      {banner ? (
        <View style={{ backgroundColor: '#fde68a', padding: 10 }}>
          <Text style={s.body}>Promo banner (plain view)</Text>
          <Text style={{ color: colors.primary }} onPress={() => setBanner(false)}>
            Dismiss
          </Text>
        </View>
      ) : null}

      {/* custom segmented tabs */}
      <View style={{ flexDirection: 'row' }}>
        {TABS.map((t, i) => (
          <Pressable key={t} onPress={() => setTab(i)} style={{ flex: 1, padding: 12, borderBottomWidth: 2, borderBottomColor: tab === i ? colors.primary : 'transparent' }}>
            <Text style={{ textAlign: 'center', color: tab === i ? colors.primary : colors.muted }}>{t}</Text>
          </Pressable>
        ))}
      </View>

      {/* list cells: container card with nested pressable image and text link */}
      <FlatList
        // BLE-729: each cell carries its data index, so a row's tap paths read `[item:N]/...` and
        // do not change when the list scrolls.
        CellRendererComponent={Tugboat.CellRenderer}
        data={ITEMS}
        keyExtractor={x => x.id}
        renderItem={({ item }) => (
          <TouchableOpacity onPress={() => setCount(c => c + 1)} style={{ flexDirection: 'row', padding: 12, gap: 12, backgroundColor: colors.card, marginBottom: 1 }}>
            <Image source={{ uri: 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7' }} style={{ width: 48, height: 48, backgroundColor: '#ccc' }} />
            <View style={{ flex: 1 }}>
              <Text style={s.rowTitle}>{item.title}</Text>
              <Text style={s.muted}>{TABS[tab]} · tap the card</Text>
            </View>
            <Pressable onPress={() => setLiked(l => !l)} hitSlop={8}>
              <Text style={s.body}>Like</Text>
            </Pressable>
          </TouchableOpacity>
        )}
      />

      <Modal visible={modal} transparent animationType="fade" onRequestClose={() => setModal(false)}>
        <View style={{ flex: 1, justifyContent: 'center', backgroundColor: '#0006', padding: 32 }}>
          <View style={{ backgroundColor: '#fff', padding: 16, borderRadius: 12 }}>
            <Text style={s.h1}>Menu</Text>
            <TouchableOpacity onPress={() => setModal(false)} style={{ paddingVertical: 12 }}>
              <Text style={s.body}>Settings</Text>
            </TouchableOpacity>
            <TouchableOpacity onPress={() => setModal(false)} style={{ paddingVertical: 12 }}>
              <Text style={s.body}>Close menu</Text>
            </TouchableOpacity>
          </View>
        </View>
      </Modal>
    </View>
  );
}
