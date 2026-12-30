# OldChat

An unofficial Character.AI client for old iPhones (iOS 6 to 10, armv7).
It talks to Character.AI directly: no proxy and no computer needed.

> Not affiliated with or endorsed by Character.AI. It relies on undocumented
> endpoints that can change or break at any time, and using it may get your
> account restricted. Character.AI's own rules, including age limits, still apply.
> Use it at your own risk.

## Compatibility
| Device / system | Status |
| --- | --- |
| iPhone 4s, iOS 9.3.6 | Used during development (not every feature confirmed) |
| iOS 6, 7, 8, 10 | Built for it, **untested** |
| iPad, iPod touch | **Untested** (iPhone layout) |

A jailbreak is required. Reports are welcome in the
[issues](../../issues): give your device, iOS version and OldChat version.

## What is supported

**Chatting**
- All your recent chats (more load as you scroll down), with the last list shown right away at launch, and a search field
- Chats open at once with their last messages, then refresh
- Older messages load when you scroll to the top
- Multiline messages: Return adds a line, the Send button sends
- Continue: tap the button with an empty field and the character goes on
- `*actions*`, `**bold**`, `_italic_`, `` `code` `` and `~~strike~~`

**Messages** (hold one)
- Copy, edit, delete
- Rewind: delete everything after that message (cannot be undone)
- Regenerate the last reply and switch between its versions

**Chat options**
- New chat, chat history, rename, choose the model
- Save the whole conversation as a text file
- Pick a persona for this character
- Lorebook, when the chat or character has one (experimental)
- Swipe a recent chat to remove the character from the list

**Discover and characters**
- For You tab, discover lists and character search
- For You and Discover show their last list while loading
- Character and creator profiles
- Save a character: picture and a .txt with tagline, description, greeting and
  definition (only when Character.AI provides it: creators can keep it private)
- Create a character, with a picture from your photos
- List of your own characters, private ones included
- Edit your own characters (experimental)

**Your account**
- Edit your name, username and bio
- Personas: create, edit, delete, set a default one
- Lorebooks: search and read them

**App**
- Update from GitHub releases, with SHA-256 verification
- Character pictures, kept on the phone after the first download
- Clear cache button showing the space used (Me tab)
- Special symbols that old iOS cannot show (bundled Noto fonts)
- Old-school look, with an optional dark theme (Me tab)

**Not supported:** voice, images inside messages, group chats, creating or editing lorebooks, changing your profile picture.

## Easter egg

There is an easter egg hidden somewhere in the app. Good luck finding it.

## Install
Download the files from the [Releases](../../releases) page.
- `OldChat.deb`: open it with Filza and tap Install.
- `OldChat.ipa`: install it with AppSync Unified.

**Updating:** open **Me > Check for updates > Download**, then **Open in Filza**
and install. The app does not install by itself.

## How to get your token
OldChat asks for your Character.AI token the first time you open it. You need a
computer for this step, once.

> **Your token is like a password: it gives access to your account.** Never
> share it, and never post it in an issue, a screenshot, a HAR export or a commit.

**Firefox**
1. Go to [character.ai](https://character.ai) and sign in.
2. Press `F12` and open the **Network** tab.
3. In the filter box, type `method:GET plus.character.ai`.
4. Press `F5` to reload the page.
5. Click one of the requests in the list.
6. Open the **Headers** tab and scroll to **Request Headers**.
7. Find `Authorization: Token 0123abcd...`
8. Copy **only the part after** `Token `.

**Chrome / Edge**
Same steps: `F12` > **Network** > filter on `plus.character.ai` > reload, click a
request whose method is GET, then **Headers** > **Request Headers** >
`Authorization`.

**Common mistakes**
- No `Authorization` line: you opened an `OPTIONS` request. Pick the `GET` one.
- "No parameters for this request": you are on the *Request* tab, not *Headers*.

**In the app**
Type or paste the token in the field and press **Go** on the keyboard. To change
it later, open the **Me** tab and tap **Change token**.

Since 0.21 the token is kept in the iOS Keychain, and a token saved by an older
version is moved there automatically. If the Keychain refuses it, it stays in the
app's preferences, unencrypted. On a jailbroken device, other software with full
access can still read it. If you
think it leaked, sign out of character.ai, sign back in, and check that the new
token is different.

## Build (Linux)
You need the toolchain from
[L1ghtmann/llvm-project](https://github.com/L1ghtmann/llvm-project/releases),
`iPhoneOS9.3.sdk` from [theos/sdks](https://github.com/theos/sdks),
[ldid](https://github.com/ProcursusTeam/ldid), `zip` and `dpkg-deb`.

    python3 build.py path/to/toolchain/bin path/to/iPhoneOS9.3.sdk path/to/ldid

The script adds a missing `liblaunch.tbd` stub to the SDK.

Tests (any PC):

    gcc -I. tests/test_md.c md.c -o /tmp/md && /tmp/md
    gcc -I. tests/test_ws.c ws.c -o /tmp/ws && /tmp/ws

## Credits and license
MIT, see `LICENSE`. Made with the help of AI (Claude).
Symbol fonts: Noto, SIL Open Font License, see `fonts/OFL.txt`. Image decoding by
[libwebp](https://github.com/webmproject/libwebp) 1.5.0 (BSD license, see
`third_party/libwebp/COPYING` and `PATENTS`).
