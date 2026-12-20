# KatGaya

*Kahan gaya paisa?* A private, offline expense tracker for Android that fills itself in from your bank SMS, notifications and email. Everything stays on the phone.

KatGaya reads the messages your bank, card and UPI apps already send you, turns them into transactions, and shows where the money went. Nothing is sent to any server. The only time it goes online is to read your Gmail over IMAP, if you turn that on.

## Features

- **Fills itself in:** bank SMS (last 3 months on first run, then new ones), notifications from apps you pick, and Gmail (read-only) are turned into transactions. Duplicates are merged and transfers between your own accounts are paired.
- **On-device AI:** a small language model ships inside the app and runs with llama.cpp on the phone. It reads messages the rules can't and suggests categories; nothing leaves the device.
- **Accounts and cards:** balances corrected from what your bank reports, credit card bills and dues, and statement import (PDF, Excel, CSV).
- **Investments:** FD, RD, PPF, bonds, gold and more, with interest worked out the way banks and India Post do. FDs are picked up from booking messages (Stable Money and banks). EPF comes from the EPFO passbook PDF, shown as your PF balance and your pension (EPS) apart. Stocks and mutual funds come from Groww reports or are entered by hand.
- **Plans:** budgets, recurring payments (rent, SIPs, EMIs, subscriptions), insurance and reminders.
- **Reports:** spending by category, month by month, daily, and net worth over a year; export to Excel or CSV.
- **Secure:** the database is encrypted (SQLite3MultipleCiphers), the key is protected by your PIN and the Android Keystore, with an optional fingerprint unlock. Screenshots are blocked. Backups are one encrypted file, locked with your PIN.

## Building

KatGaya is Android only and is installed from an APK.

You'll need:

- the Flutter SDK, Android SDK and JDK 17;
- a checkout of [llama.cpp](https://github.com/ggml-org/llama.cpp) (built into the app with CMake);
- the GGUF model file the app bundles (see [docs/MODEL.md](docs/MODEL.md)). It's about 530 MB, so it isn't in this repository: put it in `models/paisa/`, which git ignores.

Set their paths in `android/gradle.properties` (the model's is relative to `android/app`):

```properties
katgaya.llamaDir=D:/path/to/llama.cpp
katgaya.modelFile=../../models/paisa/paisa-qwen35-0.8b-q4_k_m.gguf
```

There are two builds, which install side by side:

| Flavor | App | Signed with | Notes |
|---|---|---|---|
| `dev` | KatGaya dev | Android debug key | For testing; can copy its data out over USB |
| `prod` | KatGaya | Your own key | The one you keep; no debug tools |

```sh
flutter build apk --release --flavor dev --target-platform android-arm64
flutter build apk --release --flavor prod --target-platform android-arm64
```

The `prod` build needs your signing key: put `android/key.properties` (with `storeFile`, `storePassword`, `keyAlias`, `keyPassword`) and the `.jks` next to it. Both are ignored by git.

The tests are built on real message formats, so they're kept private and aren't in this repository.

## Documentation

- [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md): what the app does and how, phase by phase.
- [docs/MODEL.md](docs/MODEL.md): the on-device model.
- [docs/MOTION.md](docs/MOTION.md): animation guidelines.

## Licence

The app's font is Poppins, under the SIL Open Font License ([assets/fonts/Poppins-OFL.txt](assets/fonts/Poppins-OFL.txt)).
