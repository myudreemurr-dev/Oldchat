# OldChat

An unofficial Character.AI client for old iPhones (iOS 6 to 10, armv7).
It talks to Character.AI directly: no proxy and no computer needed.

> Not affiliated with or endorsed by Character.AI. It relies on undocumented
> endpoints that can change or break at any time, and using it may get your
> account restricted. Character.AI's own rules, including age limits, still apply.
> Use it at your own risk.

Tested on an iPhone 4s running iOS 9.3.6 (earlier builds). **iOS 6, 7, 8 and 10
are untested**: reports are welcome.

## Features
- Recent chats, a For You tab, discover lists and character search
- Older messages load when you scroll up
- Hold a message: copy, rewind to it, regenerate, switch versions, edit, delete
- Multiline messages: Return adds a line, the Send button sends
- Continue: tap the button with an empty field and the character goes on
- Chat options: new chat, chat history, rename, chat model
- Swipe a recent chat to remove it from the list
- Character and creator profiles
- Create a character, with a picture from your photos
- Edit your own name, username and bio
- Personas: create, edit, delete, default one or one per character
- Lorebooks: search, read, and set one for a chat (experimental)
- Update check against the GitHub releases, with SHA-256 verification
- Special symbols old iOS lacks (bundled Noto fonts, SIL Open Font License)
- Character pictures (WebP is decoded with libwebp)
- `*actions*`, `**bold**`, `_italic_`, `` `code` `` and `~~strike~~`
- Old-school look, drawn entirely in code

Not supported: voice, images inside messages, editing characters, changing
your profile picture.

## Install (jailbroken device)
Download the files from the [Releases](../../releases) page.
Open `OldChat.deb` with Filza, or install `OldChat.ipa` with AppSync Unified.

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

The token is stored unencrypted in the app's preferences on your device. If you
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
MIT, see `LICENSE`. Image decoding by
[libwebp](https://github.com/webmproject/libwebp) 1.5.0 (BSD license, see
`third_party/libwebp/COPYING` and `PATENTS`).
