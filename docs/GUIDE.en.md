<img src="icon.png" width="96" align="right" alt="">

# Aitore guide

[Русский](GUIDE.md)

Aitore lives in the menu bar (the icon with equalizer bars). It adds trackpad haptics to your typing and turns the notch into a music player with karaoke, a voice assistant and a lock screen view.

All settings: **Aitore icon → Settings…** Sections are on the left, and most of them have a live example. The language is under **Language · Язык**.

- [Install](#install)
- [Island](#island)
- [Lyrics](#lyrics)
- [Lyrics themes](#lyrics-themes)
- [Lock screen](#lock-screen)
- [Voice assistant](#voice-assistant)
- [Haptics and backlight](#haptics-and-backlight)
- [If something doesn't work](#if-something-doesnt-work)
- [What goes where](#what-goes-where)
- [Support the project](#support-the-project)

## Install

1. Download **`Aitore.dmg`** from [Releases](../../../releases/latest) and open it.
2. Drag **Aitore** onto **Applications**.
3. Open Aitore from Applications. macOS blocks the first launch, because the app is not from the App Store. Click Done, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Before macOS 15, right-clicking the app → **Open** is enough.
4. Allow access when macOS asks:

| Access | What for |
|---|---|
| Input Monitoring | haptics while typing |
| Automation → Spotify or Music | song title, seeking, pause |
| System Audio Recording | an equalizer that follows the real sound (macOS 14.2 and later) |
| Microphone and Speech Recognition | voice commands |

After that the app updates itself. It checks for a new version at launch and every 6 hours. A macOS notification tells you when it was updated; switch it off in the Aitore menu. “Open at login” is there too, and under Language (macOS 13 or later).

## Island

![Island](en/island.jpg)

It appears around the notch when music plays. Point at it to open the player.

- **Works with Spotify, Apple Music, Yandex Music and other players**, and with music in the browser. The one started last is shown. Videos, calls and podcasts are left out. Choose the sources in **Island → Where the music comes from**.
- **Like, shuffle and repeat** are there only for Spotify and Apple Music: other players don't offer them.
- **Click the cover or the title** to open the player.
- **♡** likes the song, **TT** opens the lyrics, the **microphone** listens to a command.
- **Colors** come from the cover. The equalizer bars can have one color, a color each or a gradient, and all of it can flow.
- **Size** is set separately for the collapsed and the expanded island. Each button can be on the left, on the right or hidden.

![Island settings](en/set_island.jpg)

## Lyrics

![Lyrics](en/lyrics.jpg)

Open them with **TT**.

- **Click a line** to jump to it in the song.
- **Drag an edge or a corner** to resize the window, **drag the text** to move it.
- **Pinch on the trackpad** to change the text size.
- **Background:** mist, mountains, a ring, a waterfall or a mirrored wave made of dots, flowing colors or one color. The dotted ones can be combined, see “Background to the music” in the lyrics settings. They follow the voice, without it the melody, and swell before the chorus. Amount, speed and strength of everything can be set.
- **Background opacity:** at 0% only the glowing text is left.
- **Line offset** helps when the lyrics run early or late.

On multicolored covers the lines become multicolored too. You can change this, the glow, the corners and the alignment in the Lyrics section.

## Lyrics themes

![Lyrics themes](en/set_themes.jpg)

A theme decorates the lyrics of matching songs. New Year is built in: snow on the letters, Santa hats, a tree. The island dresses up too: a hat on the cover and a snowdrift along the bottom.

To make your own, describe it and click **Create a theme**:

> rain behind the text and a blue glow for sad songs

Change a theme the same way: “remove the gift, make the snow thicker” → **Change**. This needs an [AI key](#smart-assistant). Without one, everything can be changed by hand below the example.

## Lock screen

![Lock screen](en/lock.jpg)

When the Mac is locked (**⌃⌘Q**) and music plays, the cover and the lyrics appear by themselves.

- **Your password works as usual.** Touch the mouse or a key, and a card with the password field appears at the bottom. Touch ID works too. The window lets every click and key through.
- **Background:** the blurred cover, a solid color or a gradient. Dimming makes the text easier to read.
- **Glow, line colors and themes** are the same as in the lyrics window.
- **Keep the display on** is off by default, because it uses more battery.

To see it without locking the Mac: **Lock screen → Show full screen**.

> macOS has no official way for apps to draw on the lock screen, so a system update can break this feature. Logging in is not affected. It doesn't appear right after the Mac starts, before the first login.

## Voice assistant

Pause, next and previous work with every player. Finding and playing music works only in Spotify.

Click the microphone in the island and say, for example:

| Phrase | What happens |
|---|---|
| “play Frank Sinatra” | the artist, a song or your playlist of that name |
| “play the album …”, “play the playlist …” | an album or a playlist |
| “play my liked songs” | your Liked Songs in Spotify |
| “play another song” | a random song by the same artist or from the same album |
| “pause”, “next”, “back”, “like” | playback |

Commands are recognized in the language of the app.

### Logging in to Spotify

Needed once, for searching:

1. Open [developer.spotify.com](https://developer.spotify.com/dashboard) → **Create app**.
2. Put `http://127.0.0.1:43821/callback` into **Redirect URIs**, tick **Web API**, save.
3. Copy the **Client ID** into the Voice section and click **Log in to Spotify**.

### Smart assistant

Optional. With an AI key the assistant understands free requests (“play something upbeat”), answers in text and creates themes.

- **Free, with limits:** an [OpenRouter](https://openrouter.ai/keys) key.
- **Paid by use:** an [Anthropic](https://platform.claude.com) key, model Claude Haiku 5.5.

Copy the key and click **Paste** in the Voice section. It is kept in the macOS keychain. Don't send it to anyone.

## Haptics and backlight

- **Enter** gives a long fading vibration, **Space** a quick series. Other keys can have a light click.
- **Trackpad:** a click on touch, on pinch-to-zoom and on a three- or four-finger swipe.
- **The keyboard backlight** goes off on Enter and Space and fades back in. If it is off in macOS, the Aitore menu says so.

## If something doesn't work

| What happens | What to do |
|---|---|
| No haptics while typing | System Settings → Privacy & Security → Input Monitoring → turn on Aitore |
| The island doesn't appear | play a song on this Mac, check “Where the music comes from” and Automation → Spotify or Music |
| Music in the browser isn't shown | the site doesn't tell the album. Installing it as an app helps: in Safari, File → Add to Dock |
| The equalizer is off the beat | allow System Audio Recording; the first seconds after launch this is normal |
| No lyrics | the song may be missing from [LRCLIB](https://lrclib.net) |
| The assistant mentions a limit | the free requests are used up; simple commands still work |
| The laptop gets warm | turn off flowing colors or choose the Animation equalizer |

## What goes where

- **Key presses** are not recorded or sent anywhere.
- **LRCLIB** gets the title, artist, album and length of a song to find its lyrics.
- **Apple's catalogue** gets the artist, to learn the genre while the background of the lyrics listens, and also the title when a player gives no cover.
- **The sound of the player** never leaves the Mac and is not recorded. For the last 300 songs one loudness value per second is kept in `~/Library/Application Support/Aitore/songs.json`, so that the background knows what comes next.
- **Spotify** gets the searches from voice commands.
- **The AI provider** (only if you added a key) gets the phrase, recent commands, the current song and theme descriptions.
- **Speech** is recognized by macOS: on the Mac itself where supported, otherwise by Apple's servers.

## Support the project

Aitore is free, with every feature included. If you like it, you can support its development. The QR codes are in the app: **Settings → Support**.

- **By card:** [Boosty](https://boosty.to/aitur/donate)
- **TON or USDT, on the TON network only:** `UQDLMPb3A2GXQJRTVH95os8GgsoE2rp9cAPBl8CEzfjVMimm`

Thank you!
