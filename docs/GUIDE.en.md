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

At the first launch, and once for everybody after the update to 2.1.1, Aitore shows a short welcome: what it can do, what is where, how to dress up the lyrics, which access it needs, how to connect Spotify and the smart assistant. Every step can be skipped, and you can open it again later: **Language → Show the welcome**.

After that the app updates itself. It checks for a new version at launch and every 6 hours. A macOS notification tells you when it was updated, and a click on it opens the list of changes. Switch the notifications off in the Aitore menu: **Updates → Notify about updates**.

Aitore asks once whether to open at login (macOS 13 or later). You can change the answer in the Aitore menu or under Language.

The bottom of the settings window shows how many people use Aitore now and how many in all. How they are counted is described in [What goes where](#what-goes-where).

## Island

![Island](en/island.jpg)

It appears around the notch when music plays. Point at it to open the player.

- **Works with Spotify, Apple Music, Yandex Music and other players**, and with music in the browser. The one started last is shown. Videos, calls and podcasts are left out. Choose the sources in **Island → Where the music comes from**.
- **Like, shuffle, repeat and volume** are there only for Spotify and Apple Music: other players don't offer them.
- **Click the cover or the title** to open the player.
- **♡** likes the song, **TT** opens the lyrics, the **microphone** listens to a command. Then come shuffle, repeat and volume.
- **The speaker** slides out a volume slider for the player itself. It goes back in by itself after a few seconds.
- **The line being sung** is shown below the buttons when the lyrics have line times. Its size and color are under **Island → Song line**, where you can also switch it off.
- **Colors** come from the cover. The equalizer bars can have one color, a color each or a gradient, and all of it can flow.
- **Size** is set separately for the collapsed and the expanded island. Each button can be on the left, on the right or hidden.

![Island settings](en/set_island.jpg)

## Lyrics

![Lyrics](en/lyrics.jpg)

Open them with **TT**.

- **Click a line** to jump to it in the song.
- **Drag an edge or a corner** to resize the window, **drag the text** to move it.
- **Pinch on the trackpad** to change the text size.
- **Background:** mist, mountains, a ring, a waterfall or a mirrored wave made of dots, flowing colors or one color. The dotted ones can be combined, see “Background to the music” in the lyrics settings. Amount, speed and strength of everything can be set.
- **The background listens to the music:** it follows the voice, without it the melody, and swells before the chorus. This needs System Audio Recording access. The strength of voice, bass and drums is under “How the background listens to the music”.
- **Background opacity:** at 0% only the glowing text is left.
- **Font of the lyrics:** choose one of 22 macOS fonts, or "To fit the genre", and Aitore picks it by the artist's genre: one for rap, another for rock. It works in the lyrics window, on the lock screen and in the island line.
- **Line offset** helps when the lyrics run early or late.

On multicolored covers the lines become multicolored too. You can change this, the glow, the corners and the alignment in the Lyrics section.

## Lyrics themes

![Lyrics themes](en/set_themes.jpg)

A theme decorates the lyrics of matching songs and comes on by itself. Everything is in **Settings → Lyrics themes**, with a live example below the list.

**New Year is built in:** snow on the letters, Santa hats, a tree and a snowdrift. It waits for songs with words like “new year”, “santa” or “christmas” in the title, album, artist or lyrics. The island dresses up too: a hat on the cover and a snowdrift along the bottom. You can switch this off in the theme: “Hat and snow in the island”. If you deleted the theme, a button below the list brings it back.

**Your own theme, in words.** Describe it and click **Create a theme**:

> rain behind the text and a blue glow for sad songs

Change the selected theme the same way: “remove the gift, make the snow thicker” → **Change**. You can undo it. This needs an [AI key](#smart-assistant).

**By hand, without a key.** Select a theme in the list and change it below the example:

- what flies over the text (emoji, or `*` for a soft snowflake), how many, how fast, how big, in front of the text or behind it
- snow on the letters and the snowdrift along the bottom
- hats on the letters: Santa's or an emoji of your own
- the decorations in the corners can be removed
- the words by which songs are recognised, or the theme for all songs

Changes are saved by themselves. The checkbox next to a theme switches it off, the bin deletes it.

## Lock screen

![Lock screen](en/lock.jpg)

When the Mac is locked (**⌃⌘Q**) and music plays, the cover and the lyrics appear by themselves.

- **Your password works as usual.** Touch the mouse or a key, and a card with the password field appears at the bottom. Touch ID works too. The window takes no keys, and clicks only on its own buttons, cover, bar and lines.
- **Mouse control:** back, pause and next are under the cover, and you can drag the bar to seek. Click a line to jump to it in the song, or scroll through the lyrics; they return to the current line by themselves.
- **Click the cover** to hide the lyrics, click again to bring them back.
- **Neighbouring covers** stand at the sides as a carousel. Songs already played are always shown, the next one only in Spotify and after [logging in](#logging-in-to-spotify). If you logged in before the carousel existed, log out and in again once: **Settings → Voice**.
- **Background:** the blurred cover, a solid color or a gradient. Dimming makes the text easier to read.
- **Glow, line colors and themes** are the same as in the lyrics window.
- **What you can switch off:** “Control the music with the mouse”, “Neighbouring covers as a carousel”, “Lyrics on the right”, “Clock and date”. While mouse control is on, anyone at the Mac can use the buttons.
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
| “play Eminem feat Rihanna” | a song the two artists made together, a different one each time |
| “no, another track” | looks for the same song again, without the wrong one |
| “no, I meant the artist” | corrects the last command |
| “pause”, “next”, “back”, “like” | playback |

Commands are recognized in the language of the app.

If several songs share the name, the assistant asks **“Which one?”** and shows the options on the island. Say “the second one”, name the artist or click the right song. Without an answer the first one plays, and “cancel” plays nothing. You can switch this off in the Voice section: “Ask when it isn't clear which song you mean”.

### Logging in to Spotify

Needed once, for searching and for the next cover on the lock screen. Everyone uses their own Client ID, and Spotify requires its owner to have Premium.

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
- **The keyboard backlight** goes off at once on Enter and Space, then fades back in. The “Fade-in time” slider in the Keys section sets how long that takes. If it is off in macOS, the Aitore menu says so.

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
- **Spotify** gets the searches from voice commands. If you are logged in, the lock screen also asks it which song comes next.
- **The AI provider** (only if you added a key) gets the phrase, recent commands, the current song and theme descriptions.
- **Speech** is recognized by macOS: on the Mac itself where supported, otherwise by Apple's servers.
- **The user counter** (`counter.aitore.workers.dev`) gets a random number made up on this Mac, at launch and every 10 minutes while Aitore runs. Kept are the number, the day it was first seen and the time it was last seen. No name and no music. The server is run by Cloudflare, which necessarily sees the internet address a request comes from; we don't store it.

To stay out of the count, untick “Count me among those who use Aitore” under **Language · Язык**. The number is then no longer sent, and the figures at the bottom of the settings disappear. A number already recorded stays in the total.

## Support the project

Aitore is free, with every feature included. If you like it, you can support its development. The QR codes are in the app: **Settings → Support**.

- **By card:** [Boosty](https://boosty.to/aitur/donate)
- **TON or USDT, on the TON network only:** `UQDLMPb3A2GXQJRTVH95os8GgsoE2rp9cAPBl8CEzfjVMimm`

Thank you!
