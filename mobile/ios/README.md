# Glosay for iPhone

The app and the Glosay keyboard. iOS does not let keyboards use the microphone, so the app listens
while a dictation session is on (like Wispr Flow): the keyboard asks the app to start and stop,
and the app sends the finished text back through the shared App Group `group.app.glos`.

## Build

1. On a Mac with Xcode 16: `brew install xcodegen`, then in this folder run `xcodegen`.
2. Open `Glos.xcodeproj`, pick your team under Signing for both targets (Glos and GlosKeyboard),
   and make sure the App Group `group.app.glos` is enabled for both in the Apple Developer portal.
3. Run on an iPhone. In Settings → Glosay → Keyboards, turn on Glosay and Allow Full Access.

Shared logic lives in the `GlosCore` Swift package; run its tests with `swift test` in `GlosCore/`.
