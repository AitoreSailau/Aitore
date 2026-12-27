<img src="docs/icon.png" width="110" align="right" alt="">

# Aitore

A macOS menu bar app that turns the notch into a music player with karaoke, and makes your MacBook trackpad vibrate while you type.

**[Guide →](docs/GUIDE.en.md)** · **[Гид на русском →](docs/GUIDE.md)**

![Player on the lock screen](docs/en/lock.jpg)

## Music

- **Any player**: Spotify, Apple Music, Yandex Music, Tidal and others, and music in the browser. Videos, calls and podcasts are left out
- **Island** around the notch: hover for seek, previous/next, like, shuffle and repeat, with an equalizer of the real sound. Colours come from the cover; size, buttons and colours are configurable
- **Karaoke** window with synced lyrics from [LRCLIB](https://lrclib.net): resize it by any edge, click a line to jump to it, make the background fully transparent
- **Themes** for the lyrics: snow on the letters and Santa hats for New Year songs are built in, others can be described in words (needs your own AI key) or set up by hand
- **Lock screen**: the cover and the lyrics while the Mac is locked and music plays, with the covers before and after it at its sides. Buttons, the bar and the lines answer to the mouse; the password field shows as soon as you touch the mouse or a key
- **Voice assistant**: "включи альбом …", "play …", "another track". Needs your own Spotify Client ID; an OpenRouter or Anthropic key is optional

![Lyrics](docs/en/lyrics.jpg)

## Typing and trackpad

- **Enter** – long, fading vibration
- **Space** – a quick series of pulses (3 by default)
- **Other keys** – optional light click
- **Touching the trackpad** – a light click the moment a finger lands (ignored right after a key press, so resting palms don't buzz)
- **Pinch-to-zoom** – a click every few percent of zoom (and on two-finger double-tap smart zoom)
- **Three-finger swipe** – a click (or any effect) once the fingers have travelled a few percent of the trackpad, in any direction; works whatever the system does with the gesture (Spaces, full-screen apps, Mission Control). Three, four, or both finger counts, and the threshold are configurable
- Keyboard backlight goes off instantly on Enter/Space and fades back in smoothly
- Everything is configurable in **menu bar icon → Settings…** (effect, strength, pulse count, gap, fade length, backlight, zoom step, per-feature on/off)
- **Updates itself** – checks GitHub Releases at launch and every 6 hours, installs a newer build and relaunches (switch off with **menu bar icon → update automatically**)

> MacBooks have no vibrating keyboard – the feedback comes from the trackpad's Taptic Engine.

## Install

1. Download `Aitore.dmg` from [Releases](../../releases/latest) and open it.
2. Drag **Aitore** onto **Applications**.
3. The app is not notarized, so macOS blocks the first launch: open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** (before macOS 15: right-click the app → **Open**).
   If macOS says the app is damaged: `xattr -dr com.apple.quarantine /Applications/Aitore.app`
4. Grant **System Settings → Privacy & Security → Input Monitoring** to Aitore, then relaunch it.

Requires macOS 12+ (the equalizer follows the real sound from macOS 14.2) and a MacBook with a Force Touch trackpad (2015 or newer).

From the first release that has the updater (1.2) on, new versions install themselves. The app has to live somewhere you can write to (`/Applications` is fine) and must not be run straight from the disk image.

## Build

```bash
bash build.sh       # universal app in ./build/Aitore.app (ad-hoc signed: no self-update)
```

Needs Xcode Command Line Tools (`xcode-select --install`).

### Releasing a new version

Push a tag: `git tag v2.1 && git push origin v2.1`. GitHub Actions builds the app, sets its version to `2.1`, signs it and attaches `Aitore.dmg` (for people) and `Aitore.zip` (for the updater) to a release. Don't rename the repository or the zip: installed copies look for exactly these names. Running copies pick it up on their next check.

### Signing and the updater

The updater installs a downloaded app only if it is signed with the **same certificate** as the running one, so a swapped or tampered zip is rejected. For that, releases are signed with a self-signed certificate stored in the repository secrets `CODESIGN_P12_BASE64` and `CODESIGN_P12_PASSWORD` (a PKCS#12 file and its password). Builds signed ad-hoc (local `./build.sh`, pull requests) can't update themselves, and macOS asks for Input Monitoring again whenever the signature changes. To sign a local build with the same certificate set `SIGN_IDENTITY` (and `KEYCHAIN`) before running `./build.sh`.

If the certificate is ever replaced, installed copies refuse the new builds: install that one version by hand, once.

## How it works / caveats

- Key presses are observed with a listen-only `CGEventTap` (needs Input Monitoring). Nothing is logged or sent anywhere.
- Haptics use the private `MultitouchSupport` framework, because the public `NSHapticFeedbackManager` only fires while a finger touches the trackpad. If the private call fails, the app falls back to the public API (the menu shows which mode is active).
- Finger touches are detected through the same private `MultitouchSupport` framework (contact frames of the trackpad that owns the actuator). Swipes are recognised from the same finger frames (the centre of 3 or 4 fingers moving far enough), not from what macOS does with the gesture. Pinch-to-zoom uses a global `NSEvent` monitor for magnify gestures.
- If there is no vibration on keys, the menu shows **Keys: no Input Monitoring access** – grant it to Aitore (and keep the app in `/Applications`, not in Downloads). Granting access while the app runs makes it restart itself.
- Backlight uses the private `CoreBrightness` `KeyboardBrightnessClient`. It can break on any macOS update, and it will not work if the backlight is off.
- The player on the lock screen uses private `SkyLight` window server spaces, because macOS keeps ordinary windows below the lock screen. It can stop working with any macOS update; unlocking is not affected.
- Players other than Spotify and Apple Music are read from the system's Now Playing (private `MediaRemote`), through a script in the system's `osascript`, and only while something plays sound. It can stop working with a macOS update.
- The equalizer uses a Core Audio process tap on the player only, and only while music plays. Nothing is recorded.
- Song title, artist, album and length go to LRCLIB to find lyrics; title and artist go to Apple's public catalogue when a player gives no cover. With an AI key, voice phrases, recent commands, the current track and theme descriptions go to that provider.
- To count its users, the app sends a random number made up on the Mac to `counter.aitore.workers.dev` at launch and every 10 minutes (code in `counter/`). It can be switched off in Settings → Language.
- Private APIs mean this app can't be shipped on the App Store.

## По-русски

Подробный гид с картинками: **[docs/GUIDE.md](docs/GUIDE.md)**.

Menu bar приложение для Mac: музыкальный плеер у выреза с караоке, темами, голосовым помощником и экраном блокировки. При печати трекпад вибрирует (Enter — длинная затухающая вибрация, пробел — серия быстрых), а подсветка клавиатуры на Enter/пробел мгновенно гаснет и плавно загорается. Также есть вибрация при касании трекпада, при зуме щипком и при свайпе тремя пальцами. Всё настраивается в меню значка Aitore → «Настройки…». Приложение само обновляется: раз в 6 часов проверяет Releases на GitHub и ставит новую сборку, если она подписана тем же сертификатом (выпуск версии: `git tag v2.1 && git push origin v2.1`). Установка: скачай `Aitore.dmg` из Releases, перетащи Aitore в «Программы» и дай доступ Input Monitoring.

## Languages

English and Russian. The app follows the system; change it in **Settings → Language**. Texts are in `Language.swift`; `python3 tools/check-language.py` finds missing translations.

## Free and open source

Aitore is free, and the source is open under the MIT license. No ads, no paid features. If you like it, you can [support the project on Boosty](https://boosty.to/aitur/donate) or with TON / USDT (TON network only): `UQDLMPb3A2GXQJRTVH95os8GgsoE2rp9cAPBl8CEzfjVMimm`

**По-русски:** приложение бесплатное, исходный код открыт. Нет ни рекламы, ни платных функций. Если нравится, можно [поддержать проект на Boosty](https://boosty.to/aitur/donate).

## License

MIT
