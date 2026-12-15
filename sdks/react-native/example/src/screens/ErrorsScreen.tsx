import React from 'react';
import { Text } from 'react-native';
import { Button, Page, Section, s } from '../ui';
import { captureHandledError, rejectUnhandled, throwFatal } from '../errorDemo';

// BLE-658: what error tracking records. Automatic capture is on only for a launch with `errorTracking=1`
// (see src/tugboat.ts); `captureException` records in any session.
export default function ErrorsScreen() {
  return (
    <Page testID="errors-page">
      <Section title="Error tracking">
        <Text style={s.muted}>
          Handled: Tugboat.captureException with a cause and properties. Rejection: a promise nobody handles. Fatal:
          an error thrown from a timer, which ends the app in a release build.
        </Text>
        <Button testID="errors-handled" label="Capture a handled error" onPress={captureHandledError} />
        <Button testID="errors-rejection" label="Unhandled promise rejection" kind="outline" onPress={rejectUnhandled} />
        <Button testID="errors-fatal" label="Fatal JavaScript error" kind="outline" onPress={throwFatal} />
      </Section>
    </Page>
  );
}
