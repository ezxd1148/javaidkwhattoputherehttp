# Server Documentation (server.zig)

## Overview

`server.zig` is the server side of this app.

Every user that wants to run their machine as a server will run this program through `main.zig`

This Documentation consists of functions and how it works.

## Endpoints

| Request | Response |
| ------- | -------- |
| `POST /send` (body = message) | `200 OK`, `400` if empty, `413` if over 512 bytes |
| `GET /messages` | the whole log |
| `GET /messages?since=<n>` | the log after byte `n`, at most 64KB, cut at a line end. `x-next-since` header says where to continue |
| anything else | `404` |

## Server

### ChatLog

Holds `log.txt` open, plus a copy of it in memory so a GET never touches the disk.

- `open` creates `log.txt` if it's missing but never truncates it, so old messages survive a restart.
- `append` and `readSince` both take a mutex. Before this, two messages arriving at the same time could both seek to the same end of the file and one would overwrite the other.
- `readSince` returns `Chunk { text, next }`. If `since` is past the end of the log (log was deleted and the server restarted) it starts from 0 again, and `next` tells the client so.

### Server.serve

Accepts connections forever (until canceled) and runs each one with `group.concurrent`.

- At most `max_connections` (64) at once, extra connections get closed straight away.
- An `accept` error (e.g. out of file descriptors) is printed and the loop keeps going instead of killing the server.
- Canceling `serve` cancels every connection in the group, which is how the tests shut it down.

### handleConnection / handleRequest

- `handleConnection` keeps reading requests off one connection until the client hangs up or sends `Connection: close`. std.http.Server doesn't hang up by itself in that case, so without the check both sides wait forever.
- `handleRequest` matches the route with `parseRoute`, which is a pure function so it's easy to test.
- The body is read with `readerExpectContinue`. `readerExpectNone` asserts there's no `Expect: 100-continue` header, and curl sends that header for any body over 1KB, so the old code crashed on long messages.
- `cleanMessage` turns newlines into spaces, since `log.txt` is one message per line.

## Thread safety

Each connection runs at the same time as the others. The only thing they share is `ChatLog`, and that's behind a mutex. `Server.active` is an atomic counter.
