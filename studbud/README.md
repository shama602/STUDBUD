# studbud

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Gemini study plans

For a Firebase Spark (free) project, the Flutter app calls Gemini directly.
Create a local key file from the example:

```powershell
Copy-Item gemini.env.json.example gemini.env.json
```

Put your Gemini API key in `gemini.env.json`, then run the app from the project
root:

```powershell
flutter run -d chrome --dart-define-from-file=gemini.env.json
```

`gemini.env.json` is ignored by Git; do not commit it. **Important:** a key
passed into a Flutter web app is still included in the browser build and can
be extracted. Restrict the key to the Generative Language API and your allowed
web referrers, and use this direct-call setup only for a limited class demo.
For a public deployment, move Gemini requests to the Firebase Function in
`functions/` and store the key as a Firebase secret instead.

Deploying that Cloud Function requires upgrading the Firebase project to the
Blaze billing plan; it is not required for the direct-call demo above.
