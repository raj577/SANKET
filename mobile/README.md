# Sanket mobile

The Android and iOS app uses the same FastAPI backend and accounts as the web portals. Regular users can sign up with email and password or Google, and sign in with the same account on the web and mobile. The role returned by the backend determines which screens open.

- **User** — Active Signals home, signal history, filters, signal details, and Trading Coach.
- **Admin** — overview, OI and AVWAP scans with progress and review, candidate approval and publishing, the experimental watchlist, Trading Coach, signal management, day-wise performance and candle refresh, CSV export, user management, market connection settings and audit history.

## Run

Use Flutter 3.41 and Dart 3.11 or newer.

```sh
cd mobile
flutter pub get
flutter run --dart-define=API_BASE_URL=https://sankt.duckdns.org
```

The default backend is `https://sankt.duckdns.org`. Set `--dart-define=API_BASE_URL=...` when building for another backend. Use the HTTPS address serving the backend's `/api/v1` routes. A URL with the `/api/v1` suffix also works. The app stores the session in platform secure storage and restores it only on the configured backend.

For local development from the Android Emulator, use `http://10.0.2.2:8000` and run the backend on the host. HTTP is available in Android debug builds. Profile and release builds require HTTPS. On a real device, use a reachable backend host with a valid certificate.

## Mobile signup and Google sign-in

Apply the backend migrations with `python -m alembic upgrade head` from `backend`. Tap **Create an account** in the app to sign up with email and password. Google signup requires a Gmail or Google Workspace account. An account created with email and password uses that method to sign in on both clients.

1. In the Google Cloud project for the app, use a Web application OAuth client as the mobile ID-token audience. Set its ID as `GOOGLE_MOBILE_CLIENT_ID` on the backend and as a Flutter build argument. If the web portal shares the client, add the portal's callback to the client's authorized redirect URIs.
2. For [Android](https://pub.dev/packages/google_sign_in_android), register an Android OAuth client for package `com.sanket.market.sanket_mobile` and each signing certificate's SHA-1, including the Google Play signing certificate for Play builds.
3. For [iOS](https://pub.dev/packages/google_sign_in_ios), register an iOS OAuth client for bundle ID `com.sanket.market.sanketMobile`. Save the two values below in `ios/Flutter/GoogleSignIn.xcconfig`.

   ```text
   GOOGLE_IOS_CLIENT_ID = YOUR_IOS_CLIENT_ID.apps.googleusercontent.com
   GOOGLE_IOS_REVERSED_CLIENT_ID = com.googleusercontent.apps.YOUR_IOS_CLIENT_ID
   ```

4. Build with the intended HTTPS backend and mobile client ID.

   ```sh
   flutter run --dart-define=API_BASE_URL=https://sankt.duckdns.org --dart-define=GOOGLE_MOBILE_CLIENT_ID=YOUR_MOBILE_SERVER_CLIENT_ID.apps.googleusercontent.com
   ```

   The configured HTTPS backend receives the Google ID token.

## Trading Coach

Set `GROQ_API_KEY` on the FastAPI backend and restart it. The backend's `GROQ_MODEL` selects the model and defaults to `openai/gpt-oss-20b`. The app sends chat text to the authenticated `POST /api/v1/coach/chat` endpoint. FastAPI sends the question and up to four recent exchanges to [Groq](https://console.groq.com/docs/text-chat). Conversations live in the app until it closes or the user signs out.

The Coach tab explains hedges, risk, paper trading, and trading journal habits with educational examples. Its replies are separate from the app's published signals.

## Firebase notifications

- For Android, place the Firebase Android app configuration for `com.sanket.market.sanket_mobile` at `android/app/google-services.json` before building. The local file is ignored by Git.
- For iOS 15+, register `com.sanket.market.sanketMobile` in the same Firebase project. Add its `GoogleService-Info.plist` to the Runner target and configure APNs in Firebase and push signing in Xcode.
- On the FastAPI server, apply the Alembic migration and set `FIREBASE_PROJECT_ID=marktnotificationsystem` for this Firebase project. Grant the backend runtime service identity permission to send FCM messages and make its Application Default Credentials available in the container. Another option is to mount service-account credentials on the server and set `FIREBASE_CREDENTIALS_FILE` to the in-container path. Keep these server credentials outside the mobile project.
- After signing in, allow device notifications. The notification bell in the app can retry registration. Admins receive scan-completion or failure alerts. Signed-in devices receive target-hit and new-pick alerts. The new-pick alert includes the stock symbol and is sent when the approved candidate is published to the user panel.

To check delivery, sign in on a Google Play-enabled Android device or emulator, then publish a test pick from an admin account on a test backend. Verify the alert shows the stock and opens its signal. Use a test scan and a target crossing to verify the other alerts.

## Checks and builds

```sh
flutter analyze
flutter test
flutter build apk --debug
```

To distribute through Google Play, configure release signing before building an app bundle. To build or sign for iOS, open the project on macOS with Xcode.
