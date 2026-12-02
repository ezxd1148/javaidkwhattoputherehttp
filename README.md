# httpchat (formerly javaidkwhattoputherehttp)

## Overview

> DISCLAIMER FOR REVIEWERS
> There are 2 branch in this repo, first is main which is all the code that I handcoded and shipped.
> Second is AI-Modified which as the name speaks for themselves is helped with AI. 
> I shipped this project with only the main branch. After I shipped, I got curious on how AI will write my project
> So I made another branch(2/12/2026) for the sole purpose of pleasing my curiousity and learning.
> Please review only the main branch, as the demo release is also built from the main branch only

This project was supposed to be a basic java things like website. But I decided I want to be different. So I coded a whole CLI messaging app in Zig and wrote everything myself with only std library. This includes the printing, the taking input, client, server and everything. I mostly refer to CS:APP as the architecture reference but if im stuck I admit i use claude to help me understand/debug but THERE ARE NO CLAUDE CODE IN MY CODE everything is written by hand. Meaning its ALL ME.

**IMPORTANT**

Only stable version is the linux one, windows one can be used but only for server, in client side it wont work because of some error.

## Tech Stack

- Zig
- Soul from the underworld

## How it was made

Initially, I got bored of python. Then I decided to move to java. Then I also decided Java is boring. Then I was like "damn i should really do something" then that is when the idea of chatting cli app on http protocol goes in my mind. I manage my own memory and thats the fun of it. I ran into so much leaks(thats why i use safeallocator), SO much error that I dont even know exist. In the end I did it finally.

### How it was made (in tech terms)

I wrote 3 different file which is `main.zig`, `client.zig` and `server.zig`. As the name suggests, each of them do different task and `main.zig` as the central file.

`main.zig`:

This is where it all starts, menu selection logic, URI parsing for both client and server.

`client.zig`:

Handles the post and get of endpoints from server.

`server.zig`:

Open up endpoints so that it is reachable from client.

## Quickstart

Grab the binary for your OS from [Releases](https://github.com/ezxd1148/javaidkwhattoputherehttp/releases):

| OS | File |
| ---- | ------ |
| Windows | `zigchat-windows-x86_64.exe` |
| Linux | `zigchat-linux-x86_64` |
| macOS (Apple Silicon) | `zigchat-macos-arm64` |
| macOS (Intel) | `zigchat-macos-x86_64` |

Linux or macos should run `chmod +x zigchat-*`

To start the server, just run the file and choose server option which is `2`

Enter 0.0.0.0, then your desired port. then you are set!

REMEMBER your IP should be reachable to client

[![asciicast](https://asciinema.org/a/1274529.svg)](https://asciinema.org/a/1274529)

To start as client, do the same as server except choose client option which is `1`

Enter Server IP, the port opened there, then your name. Then you are set!

Type a message and press enter to send it. Messages from everyone show up by themselves (on this branch; on main you have to switch between send and read mode).
Put in `q` to quit as client and go through the selection process again.

## Building from source (AI_Modified branch)

Needs Zig 0.17.1.

```
zig build                # binary in zig-out/bin/zigchat
zig build test           # runs the tests
```

What the AI changed on this branch and why: [docs/ai-review.md](docs/ai-review.md)

What I did well, what I can do better, and things to keep in mind (main vs AI_Modified): [docs/learning-notes.md](docs/learning-notes.md)

## Usage of AI

I used Claude to help me debug and understand concept. No any claude coding in any of my code. Also, I mainly refer to CS:APP(Computer Architecture: A Programmer's Perspective) topic 11 on network programming so im learning something. But because the book is focusing on C, I had to search(and ask claude) on how to do it the Zig way.

I would also appreciate if Hack Club is willing to send me physical copy of it :cry:
