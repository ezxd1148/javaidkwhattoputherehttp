# Learning notes: main vs AI_Modified

Written by Claude after comparing the handcoded `main` branch with `AI_Modified`. It's feedback on the handcoded version, for learning. It isn't a grade.

Line references like `main:src/server.zig:55` point at the `main` branch. To see them: `git show main:src/server.zig`.

## The two branches at a glance

| | main (handcoded) | AI_Modified |
|---|---|---|
| Source lines (without tests) | ~285 | ~500 |
| Tests | 1 template test | 21 tests, including ones that start a real server |
| Reading messages | switch to GET mode, type something, `q`, switch back | one screen, new messages show up by themselves |
| Server storage | `log.txt`, reopened on every request | `log.txt` opened once, plus a copy in memory, behind a mutex |
| Concurrency | `std.Thread.spawn` + `detach` per connection | `std.Io.Group.concurrent` per connection, capped at 64 |
| What a client gets on GET | first 1KB of the log | everything after the byte offset it already has |
| Bad input | most of it crashes or exits | asks again |

Most of the extra code isn't new features. It handles cases main didn't: big messages, missing files, two clients at once, the server going away, typos. That's normal. Going from "works on my machine" to "works when other people use it" is usually most of the code.

---

## What you did well (as a beginner, honestly well)

**You picked something hard and finished it.** You built a networked, multithreaded program in Zig with only the standard library, on the brand-new `std.Io` interface (0.16/0.17), which has barely any tutorials yet. Most people would have stopped at "hello world over TCP". You shipped binaries for 4 platforms.

**Your memory discipline is good.** Nearly every allocation has its `defer allocator.free(...)` on the very next line (`main:src/main.zig:16, 28, 32, 38, 54, 58, 78, 98`, `main:src/server.zig:10-13`). That's the right habit, and it's why the leaks you did have were all in one place (`fetchTexts`), not everywhere.

**You used types, not strings, for choices.** `const Route = enum { send, messages }` with a `switch` (`main:src/main.zig:40, 69`) is exactly how Zig wants it done. The compiler checks that you handled every case.

**You handled the normal way a connection ends.** `error.HttpConnectionClosing => break, //client hung up` (`main:src/server.zig:22`) shows you understood that a client leaving is normal and not a failure. Plenty of beginners treat every error the same.

**The server checks method *and* path** (`main:src/server.zig:29, 37`). Your commit history shows you tested that on purpose (`/sends`). Testing the case that *shouldn't* work is a real engineering habit.

**You thought about Windows.** Trimming `\r` (`main:src/main.zig:134`) is the kind of detail people only learn after it bites them.

**The client checks status codes** (`SendFailed`, `BadStatusNotOK`) instead of assuming every request worked.

**`printInput` uses `comptime` + `anytype`** to wrap a formatted print. That means you understood how Zig's `print` gets its format string checked at compile time.

**You learned from a real source.** CS:APP chapter 11 is the right book, and a thread per connection is the right first concurrency model (CS:APP ch. 12 builds from exactly there).

**You documented and you were honest.** There are docs for each file, commit messages say what changed and why ("Its 2am and I have fixed the client bug..."), and the README says plainly what's bad ("its very bad design i know"). Knowing where your weak spots are is most of the way to fixing them.

---

## What you can do better

Each of these comes from a real bug in main. They're grouped by the habit behind them, because the habit is what carries over to your next project.

### 1. Every fixed-size buffer needs a "what if it's bigger?" answer

- `fetchTexts` reads 1024 bytes of the log, ever (`main:src/server.zig:55`). After about 30 messages, nobody sees new ones.
- Message bodies get cut short at 1028 bytes (`main:src/server.zig:31`).
- Lines over 1024 bytes crash `readUserInput`.

**Habit:** whenever you write `[1024]u8`, decide out loud what happens at 1025. Either loop until you've read everything, or reject it with a clear error (like the `413` on AI_Modified). Silently cutting data short is the worst option because nothing tells you it happened.

### 2. Pair every open with a close, the same way you pair alloc with free

You do `alloc` + `defer free` perfectly. But `fetchTexts` opens a directory and a file and closes neither (`main:src/server.zig:46, 48`). That's 2 leaked file descriptors per GET. After a few thousand GETs, `accept` fails and the server exits.

**Habit:** `openFile`, `openDir`, `connect`, `accept`, `listen` all return something you must close. Write the `defer x.close(io)` on the very next line, every time, just like `free`.

### 3. Anything two threads touch needs a lock

`saveFile` runs on many threads at once. Two of them can both find the end of `log.txt`, both write there, and one message disappears. AI_Modified measured this: 40 messages sent at once, 38 saved.

Also, `docs/server.md` on main says handleConnection "is thread-safe". It wasn't. That's an easy trap: the *function* has no shared variables, but the *file* is shared.

**Habit:** for every thread you spawn, list what it shares with other threads (files, globals, pointers). Each of those needs a `Mutex`, or an atomic, or a design where only one thread owns it.

### 4. Every request must get exactly one response

When neither `if` matches in `handleConnection`, nothing is sent (`main:src/server.zig:29-40`), so the client waits until it gives up. With HTTP, silence is a bug. Send `404`, `400`, whatever fits, but send something.

**Habit:** use `if / else if / else` (or a `switch`) so that "none of the above" is a branch you have to write.

### 5. Decide which errors should end the program

`try` is easy to sprinkle around, but `try` inside a loop that is supposed to run forever turns one bad event into "everything stops":

- `try sUser.accept(io)` (`main:src/main.zig:121`): one failed accept kills the server for everyone.
- `try client.sendMessage(...)` (`main:src/main.zig:104`): a server hiccup closes the client.
- `try std.fmt.parseInt(...)` on a port (`main:src/main.zig:34, 60`): a typo exits the program.

**Habit:** for each `try`, ask "should this end the whole program?" If not, `catch` it, print something useful, and carry on or ask again.

### 6. Check length before indexing

`methodServer[0]` (`main:src/main.zig:40`) panics if the user just presses enter. In `ReleaseFast` builds the check is gone and it's undefined behavior instead. Any time you write `x[0]`, ask whether `x` can be empty.

### 7. Readers and writers should live as long as the thing they read

`readUserInput` creates a new stdin reader for every line (`main:src/main.zig:132`). The reader fills its buffer with *as much as is available*. If you paste 3 lines, the first reader grabs all 3, returns 1, and is thrown away with the other 2 inside it. That's why `printf '2\n127.0.0.1\n8080\n' | zigchat` fails on main.

**Habit:** make one reader (and one writer) per stream, near `main`, and pass a pointer around.

### 8. Do the operation instead of checking first

`saveFile` lists the whole directory to see if `log.txt` exists, then opens or creates it (`main:src/server.zig:62-85`). It's slow, and between the check and the open another thread can create the file. That's a classic race called TOCTOU, short for "time of check to time of use".

`createFile(..., .{ .truncate = false })` does "open it, or create it if missing" in one atomic step. Also, `iterate.reader.state != .finished` reaches into the iterator's private internals. If you need that, there's usually a public way you haven't found yet.

### 9. Separate logic from I/O so you can test it

On main, the routing, the parsing and the file writing are all mixed into `handleConnection`, so the only way to test anything is to run the whole app by hand. On AI_Modified, `parseRoute`, `cleanMessage`, `parsePort` and `ChatLog` are small functions with no network involved, and each has a test. Even the full server gets tested by starting it on port 0 (a random free port) inside a test.

**Habit:** if a function decides something (is this a valid port? which route is this?), make it a pure function that takes values and returns a value. Then `test "..." {}` is three lines.

### 10. Smaller things

- `if (std.mem.eql(u8, path, "send"))` (`main:src/main.zig:103`) compares strings when you already have the `Route` enum. Switch on the enum.
- `saveFile` dupes the message before writing it (`main:src/server.zig:91`). `write` takes `[]const u8`, so the copy isn't needed.
- `printInput` prints *output*, so a name like `print` or `say` would be less confusing.
- Don't commit build output or runtime data. `dist/` (17MB, including a 5MB Windows `.pdb` debug file) and `log.txt` were in git. Binaries go on GitHub Releases, and `.gitignore` the rest.
- `src/root.zig` and most of `build.zig` were still the `zig init` template. Delete what you don't use so readers don't wonder what it does.

---

## Things to keep in mind going forward

**Reproduce first, then fix.** Every bug in `docs/ai-review.md` was shown failing on main *before* it was fixed: with `curl`, with a pipe into stdin, with `ls /proc/<pid>/fd | wc -l` for the leak. If you can't make a bug happen on demand, you can't know you fixed it. `curl -v` is the best HTTP debugging tool you have.

**Write the test before the fix.** A test that fails before your change and passes after it proves the change did something. `zig build test` + `std.testing.allocator` also catches every leak in the tested code for free, because the test fails if anything isn't freed.

**The network is hostile, even on a LAN.** Anyone who can reach your port can send any bytes, any size, any number of times. Have a maximum for message size, connection count and response size. Binding to `0.0.0.0` means "every network this machine is on". The chat is still plain HTTP with no login, so anyone can read it or post as any name. That's fine for learning, but keep it off the public internet.

**HTTP has corners you'll only find by hitting them.** Two that bit this project:
- curl sends `Expect: 100-continue` for bodies over 1KB. `readerExpectNone` asserts that header isn't there, so the server crashed.
- `Connection: close` means "I'm done", but `std.http.Server` won't hang up for you in every case, so your loop has to.

**Build mode matters.** Debug and `ReleaseSafe` turn out-of-bounds indexing into a clear panic. In `ReleaseFast` the same bug is undefined behavior, which can do anything. Ship `ReleaseSafe` unless you've measured a reason not to.

**Zig's std changes a lot between versions, so read the source.** `std.Io` was rewritten recently and blog posts are already out of date. The fastest answer is usually in the std source itself (`lib/std/Io/Reader.zig`, `lib/std/http/Server.zig`). That's how the `readerExpectNone` crash and the `Connection: close` hang were found. Pin your Zig version in the README so others can build it.

**Polling vs pushing is a real trade-off.** AI_Modified has clients ask "anything new since byte N?" every second. It's simple, it survives restarts, and it works through any network. The cost is up to a second of delay and constant small requests. The next steps up are *long polling* (the server holds the GET open until there's news) and *Server-Sent Events*. Both would make good follow-up projects.

**AI is a good reviewer, not a replacement for the parts you're learning.** You did this the right way: you wrote it yourself and used AI to explain things. AI_Modified is useful as a *diff to study*. Try taking one bug from the table in `docs/ai-review.md`, fixing it yourself on a branch off `main` without looking, and then comparing. That will teach you more than reading the finished version.
