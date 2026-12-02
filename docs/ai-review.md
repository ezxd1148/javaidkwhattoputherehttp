# AI review of the handcoded version (AI_Modified branch)

Everything here was done by Claude on the `AI_Modified` branch. `main` is untouched.
Compare with `git diff main -- src/`.

Zig version: **0.17.1** (same as `minimum_zig_version` in `build.zig.zon`).

## How it was checked

Every bug in the table was reproduced against the **original** binary first (with curl, or by piping input into it), then fixed, then rechecked against the new binary the same way. Each one also has an automated test now, and the tests were run and seen failing before the fix was written.

```
zig build test --summary all     # 21 tests: unit tests + real server on a random port
```

## Bugs found and fixed

| # | Bug (in main) | Where | What it looked like | Fix |
|---|---|---|---|---|
| 1 | GET only ever returned the first 1KB of `log.txt` | `fetchTexts` | after ~30 messages, new ones never showed up (it returned the *oldest* 1KB) | `ChatLog.readSince` returns what's after the client's offset |
| 2 | Every GET leaked 2 file descriptors, and the reply buffer leaked memory | `fetchTexts`, `handleConnection`, `userClient` | fds went 7 → 107 after 50 GETs. When they run out, `accept` fails and its `try` exits the whole server | log file opened once, everything freed, `accept` errors don't kill the server |
| 3 | GET before anyone sent a message failed | `fetchTexts` | `FileNotFound`, connection dropped with no reply | `ChatLog.open` creates `log.txt` at startup |
| 4 | Unknown routes got no response at all | `handleConnection` | `curl /foo` hung until timeout | `404` (and `400` for bad `since=`) |
| 5 | Messages sent at the same time overwrote each other | `saveFile` | 40 concurrent sends → 38 lines | mutex around the log |
| 6 | Bodies over 1KB from curl crashed the server | `readerExpectNone` | it asserts there's no `Expect: 100-continue`, and curl sends that for bodies over 1KB | `readerExpectContinue` |
| 7 | Piped or pasted input lost lines | `readUserInput` | a new reader per call threw away what the old one buffered. `printf '2\n127.0.0.1\n8080\n' \| zigchat` died with `EndOfStream` | one stdin reader for the whole program |
| 8 | Bad input crashed the app | `main` | empty method → index out of bounds panic. Bad port/IP or empty menu choice → exit | everything asks again |
| 9 | Server down = client exits | `userClient` | `try client.sendMessage` | prints "Could not send", keeps going |
| 10 | Messages over 1028 bytes silently cut short, the rest of the body left unread | `handleConnection` | | 512 byte limit, `413` if over |
| 11 | Unlimited threads | `userServer` | one detached thread per connection, no limit | at most 64 at a time |

Found while writing the new code, not in main:

- `Connection: close` + a body that was already read leaves `std.http.Server` waiting for a second request while the client waits for the socket to close. `handleConnection` now hangs up itself.
- If the server's log gets shorter than what a client has seen (log deleted, server restarted), a client that adds up lengths itself reprints the whole log every second. The server sends `x-next-since` and the client uses that.

## The big change: one chat screen

Before: pick POST to talk, or pick GET and type something to see messages, then `q` to swap.

Now: after IP, port and **your name**, you're in one screen. Type to send. New messages from everyone show up by themselves (polled every second in the background with `io.concurrent`). `q` goes back to the menu. When you join you also get the history.

## Other changes

- Server: `std.Thread.spawn` + `detach` → `std.Io.Group.concurrent`. Canceling the group stops every connection, which is how the tests start and stop a real server.
- Newlines in a message become spaces (one message per line in `log.txt`).
- stdin/stdout use `readerStreaming`/`writerStreaming`, since they are streams and not files you can seek in. **This might be what broke the Windows client, but it's untested**: Windows builds now cross-compile, but I had no Windows machine to run them on.
- `build.zig`: exe is now `zigchat`, the template `root.zig` is gone, and `zig build test` runs the real tests.
- `dist/` binaries (17MB incl. a 5MB `.pdb`) and the test `log.txt` are no longer tracked. They're in `.gitignore`. The files are still on disk, and they're still in git history.

## Not done (on purpose)

- **Security**: still plain HTTP, no login, and anyone can send as any name. Fine for a LAN toy, not for the internet.
- **Log grows forever**: the server keeps the whole log in memory and on disk.
- **Polling, not pushing**: polling every second is simple and works through everything. Long polling or server-sent events would be faster and lighter, but would need a lot more code.
- **Typing while a message arrives**: the new message is printed over your prompt and the prompt is drawn again, but half-typed text on that line isn't redrawn. Fixing that properly means raw terminal mode.
