# Server Documentation (server.zig)

## Overview

`server.zig` is the server side of this app.

Every user that wants to run their machine as a server will run this program through `main.zig`

This Documentation consists of functions and how it works.

## Server

### handleConnection

This function can be used in threading. Meaning it is thread-safe
