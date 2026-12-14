# Verify Responder Roadmap phone alerts on iPhone

Current builds generate local alerts from new department work on sync while the
app is open. They do not register a remote push token. The new **Send a test
alert** action checks local delivery only and does not create any training or
inbox records.

## Verify the local alert build

Use a signed test build on a physical iPhone linked to a test department:

1. In Roadmap, open **Settings → Phone notifications** and tap **Send a test
   alert**. Allow notifications when iOS asks, then confirm a banner or a
   Notification Center entry. Check banner and Focus settings if sound or the
   banner is suppressed.
2. Turn on Assignments. After an initial sync, assign a new test assignment to
   the linked account. Leave the app open, confirm a single iPhone alert when
   the app syncs, and verify that the assignment appears in the inbox.
3. Repeat with notifications denied in iOS. The app should explain how to
   re-enable them; the inbox must continue syncing normally.

## Separate work for locked-screen/closed-app delivery

The backend already has a Firebase send path. Do not claim that background
delivery works until all of these are verified:

- Configure the matching Firebase iOS app and link an APNs authentication key
  in Firebase; keep keys and service credentials out of the repository.
- Enable Push Notifications on the signed iOS App ID and provisioning profile.
  Restore app-side token registration/refresh and disable registration when the
  account disconnects or has opted out. Keep notification settings honored
  without duplicate local and remote alerts.
- Set the Firebase service account in the backend's production environment for
  the same Firebase project. Verify token registration and foreground/background
  delivery with a signed TestFlight build and a test-department account, then
  ship an App Store update.
