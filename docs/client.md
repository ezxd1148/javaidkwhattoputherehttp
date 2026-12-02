# Client Documentation (client.zig)

## Overview

`client.zig` is the 'client' side of this app meaning every user who wants to communicate through this app will sign in as a client.

It only does the HTTP calls. The chat loop itself (reading what you type, printing new messages) lives in `userClient` and `pollMessages` in `main.zig`.

Both functions take `baseUrl`, which is `http://<ip>:<port>`, and build the full URL themselves.

## Client

### sendMessage

- POSTs the message to `/send`. The message is already `"<name>: <text>"`, `main.zig` adds the name.
- keep_alive is false because every request is a one-off.
- `sendBodyComplete` wants a mutable slice, so the message is duped first.
- Reads and discards the response body, then returns `error.SendFailed` if the status isn't 200 (empty message, message too long, ...). `main.zig` prints that instead of crashing.

### getMessages

- GETs `/messages?since=<n>`, where `n` is how many bytes of the log we already have.
- Returns `Messages { text, next }`. `text` is the new lines (caller frees), `next` is what to pass as `since` next time.
- `next` comes from the server's `x-next-since` header. The client doesn't just add `text.len` itself, because if the server's log got shorter (deleted and restarted) the client would be ahead forever and print the whole log every second.
- The header is read before `response.reader()`, which invalidates the header strings.

## Chat loop (main.zig)

- `userClient` asks for IP, port and your name, then starts `pollMessages` with `io.concurrent` and reads what you type on the main thread.
- `pollMessages` asks for new messages every second and prints them. It prints "Lost the server" once if the server goes away, and "Reconnected" when it's back.
- Typing `q` cancels the poller and goes back to the menu.
- `printInput` takes a mutex so the poller and the prompt don't write over each other.
