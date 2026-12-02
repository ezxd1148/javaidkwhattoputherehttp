# DOCUMENTATION

## Architecture

The server keeps every message in `log.txt` (one per line). Clients don't get pushed anything. Each client asks `GET /messages?since=<n>` once a second, where `n` is how many bytes of the log it already has, and the server sends only what's newer.

That's why the old idea of a file per client isn't needed: the byte offset is the client's "read up to here" marker, and the client keeps it in memory.

```
client (you type)  ── POST /send "bob: hi" ──────────────►  server ── append ──► log.txt
client (poller)    ── GET /messages?since=42 (every 1s) ──►  server ── read ───┘
                   ◄─ new lines + x-next-since: 50 ────────
```

- [client.md](client.md)
- [server.md](server.md)
- [ai-review.md](ai-review.md): what the AI found and changed on this branch, and why
- [learning-notes.md](learning-notes.md): main vs AI_Modified, what went well, what to do better, things to keep in mind
