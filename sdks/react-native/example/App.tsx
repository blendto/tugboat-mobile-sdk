import React, { useEffect } from 'react';
import { Pressable, Settings, Text, View } from 'react-native';
import { NavigationContainer, createNavigationContainerRef } from '@react-navigation/native';
import { Tugboat } from '@tugboat-ai/react-native';
import { createNativeStackNavigator } from '@react-navigation/native-stack';
import { createBottomTabNavigator } from '@react-navigation/bottom-tabs';
import { SafeAreaProvider } from 'react-native-safe-area-context';
import { CartProvider } from './src/data';
import { init } from './src/tugboat';
import HomeScreen from './src/screens/HomeScreen';
import CatalogScreen from './src/screens/CatalogScreen';
import ProfileScreen from './src/screens/ProfileScreen';
import BrowseScreen from './src/screens/BrowseScreen';
import CartScreen from './src/screens/CartScreen';
import ShippingScreen from './src/screens/ShippingScreen';
import PaymentScreen from './src/screens/PaymentScreen';
import ScrollPlaygroundScreen from './src/screens/ScrollPlaygroundScreen';
import PagerScreen from './src/screens/PagerScreen';
import NetworkScreen from './src/screens/NetworkScreen';
import ErrorsScreen from './src/screens/ErrorsScreen';
import RealisticScreen from './src/screens/RealisticScreen';
import TextInputLabScreen from './src/screens/TextInputLabScreen';
import MaskLevelLabScreen from './src/screens/MaskLevelLabScreen';
import MaskLabScreen, { MaskLabCoverScreen, MaskLabPushScreen, MaskLabTabsScreen } from './src/screens/MaskLabScreen';

export type RootStackParams = {
  Tabs: undefined;
  Browse: undefined;
  Cart: undefined;
  Shipping: undefined;
  Payment: undefined;
  ScrollPlayground: undefined;
  Pager: undefined;
  Network: undefined;
  Errors: undefined;
  Realistic: undefined;
  MaskLab: undefined;
  MaskLevelLab: undefined;
  TextInputLab: undefined;
  MaskLabPush: undefined;
  MaskLabCover: undefined;
  MaskLabTabs: undefined;
};

const navigationRef = createNavigationContainerRef();
Tugboat.trackNavigation(navigationRef);

const Stack = createNativeStackNavigator<RootStackParams>();
const Tab = createBottomTabNavigator();
const ProfileStack = createNativeStackNavigator();

// A navigator that mounts late (the Profile tab is lazy): it sends `push` for its first route.
function ProfileTab() {
  return (
    <ProfileStack.Navigator screenOptions={{ headerShown: false }}>
      <ProfileStack.Screen name="ProfileHome" component={ProfileScreen} />
    </ProfileStack.Navigator>
  );
}

const icon = (glyph: string) => () => <Text>{glyph}</Text>;

function Tabs() {
  return (
    <Tab.Navigator
      screenLayout={Tugboat.screenLayout}
      screenOptions={{ headerShown: false }}>
      <Tab.Screen name="Home" component={HomeScreen} options={{ tabBarIcon: icon('🏠'), tabBarButtonTestID: 'tab-home' }} />
      <Tab.Screen name="Catalog" component={CatalogScreen} options={{ tabBarIcon: icon('🛍'), tabBarButtonTestID: 'tab-catalog' }} />
      <Tab.Screen name="Profile" component={ProfileTab} options={{ tabBarIcon: icon('👤'), tabBarButtonTestID: 'tab-profile' }} />
    </Tab.Navigator>
  );
}

export default function App() {
  useEffect(() => {
    init();
  }, []);
  // The mask level lab (BLE-781): `-tugboatLevelLab 1` on the launch command line shows its one screen.
  if (Settings.get('tugboatLevelLab')) {
    return (
      <View style={{ flex: 1, paddingTop: 50 }}>
        <MaskLevelLabScreen />
      </View>
    );
  }
  return (
    <SafeAreaProvider>
      <CartProvider>
        <NavigationContainer ref={navigationRef}>
          {/* screenLayout: a tab bar is rooted at the `Tabs` route on every tab (BLE-738). */}
          <Stack.Navigator screenLayout={Tugboat.screenLayout}>
            <Stack.Screen name="Tabs" component={Tabs} options={{ title: 'Tugboat Replay Demo' }} />
            <Stack.Screen name="Browse" component={BrowseScreen} options={{ title: 'Browse feed' }} />
            <Stack.Screen
              name="Cart"
              component={CartScreen}
              options={{
                title: 'Your cart',
                // A React Native Pressable as a native header button: the regression gate for taps in a
                // navigation bar (BLE-683; iOS `Host#0/Pressable#cart-header-help`).
                headerRight: () => (
                  <Pressable testID="cart-header-help" accessibilityRole="button" accessibilityLabel="Help" onPress={() => {}}>
                    <Text>Help</Text>
                  </Pressable>
                ),
              }}
            />
            <Stack.Screen name="Shipping" component={ShippingScreen} />
            <Stack.Screen name="Payment" component={PaymentScreen} />
            <Stack.Screen name="ScrollPlayground" component={ScrollPlaygroundScreen} options={{ title: 'Scroll playground' }} />
            <Stack.Screen name="Pager" component={PagerScreen} options={{ title: 'Paging list' }} />
            <Stack.Screen name="Network" component={NetworkScreen} />
            <Stack.Screen name="Errors" component={ErrorsScreen} />
            <Stack.Screen name="Realistic" component={RealisticScreen} />
            <Stack.Screen name="MaskLab" component={MaskLabScreen} options={{ title: 'Mask lab' }} />
            <Stack.Screen name="MaskLevelLab" component={MaskLevelLabScreen} options={{ title: 'Mask level lab' }} />
            <Stack.Screen name="TextInputLab" component={TextInputLabScreen} options={{ title: 'Text input lab' }} />
            <Stack.Screen name="MaskLabPush" component={MaskLabPushScreen} options={{ title: 'Mask lab push' }} />
            <Stack.Screen name="MaskLabCover" component={MaskLabCoverScreen} options={{ presentation: 'transparentModal', headerShown: false, animation: 'none' }} />
            <Stack.Screen name="MaskLabTabs" component={MaskLabTabsScreen} options={{ title: 'Mask lab tabs' }} />
          </Stack.Navigator>
        </NavigationContainer>
      </CartProvider>
    </SafeAreaProvider>
  );
}
