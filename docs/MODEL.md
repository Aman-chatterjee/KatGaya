# On-device model (smarter reading)

KatGaya reads bank SMS with rules first (instant), then a small language model
on the phone re-reads each new captured transaction in the background to name
the merchant, pick the category, find a missed balance and remove messages
where no money moved (failed payments, reminders, offers, OTPs).

Everything runs offline. The app has no INTERNET permission; the model engine
(llama.cpp) is compiled into the app with its download/HTTPS parts switched off.

## Model

- **Paisa 0.8B** — `paisa-qwen35-0.8b-q4_k_m.gguf` (529 MB, Apache-2.0),
  from huggingface.co/abhishek4official/paisa-qwen3.5-0.8b. Fine-tune of
  Qwen3.5-0.8B for Indian bank/UPI SMS.
- Its system prompt is in `lib/ai/paisa_prompts.dart`, copied word for word
  from the model's `app_prompts/prompts.json` (don't edit it).
- Local copy: `models/paisa/` in the project (ignored by git).

## Putting the model on the phone

The model is not inside the APK (too big). Copy it once over USB:

```
adb shell mkdir -p /sdcard/Android/data/com.example.expense_tracker/files/models
adb push models\paisa\paisa-qwen35-0.8b-q4_k_m.gguf /sdcard/Android/data/com.example.expense_tracker/files/models/paisa.gguf
```

Push it *after* installing the app: Android may clear that folder when it
(re)creates it. On the first load the app moves the file into its private
storage (`files/models/paisa.gguf`), where installs with `adb install -r`
keep it; uninstalling deletes it. Settings › Automatic capture › On-device AI
shows whether it was found.

## What the model may change

Only unreviewed captured transactions (`lib/ai/model_review.dart`):

| Model says | Effect |
|---|---|
| failed_transaction, bill_reminder, otp, promo, scam | transaction removed; the message is never added again |
| transaction, same amount and direction as the rules | title = merchant (unless the rules found e.g. "Two-wheeler insurance · …"), category (unless you taught one), balance if that number is in the message |
| transaction, different amount or direction | nothing changed (shown as "left as is") |
| account_info, other | nothing changed |

Reviewed transactions are never touched.

## Building

The engine is built from the llama.cpp source at `katgaya.llamaDir`
(`android/gradle.properties`, currently `D:/SDKs/Flutter/llama.cpp`), for
arm64-v8a only:

```
flutter build apk --release --target-platform android-arm64
```

Native code: `android/app/src/main/cpp/` (CMake + JNI bridge),
`LocalModel.kt` (channel `katgaya/model`, one background thread).


## Bundled in the APK (current)

The SMS model ships inside the APK: Gradle copies `katgaya.modelFile`
(android/gradle.properties) to `assets/models/paisa.gguf`, stored
uncompressed. On first use the app copies it to private storage
(`files/models/paisa.gguf`); it does so again when the bundled file's size
changes or after app data is cleared. No adb push is needed any more. Cost:
the APK is about 560 MB and the phone holds two copies (~1.1 GB).

The later assistant model will NOT be bundled: the user downloads it in a
browser and picks the file in the app (no INTERNET permission).
