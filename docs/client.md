# Client Documentation (client.zig)

## Overview

`client.zig` is the 'client' side of this app meaning every user who wants to communicate through this app will sign in as a client.

This documentation covers everything for `client.zig` including the functions, memory allocation and how it works

## Client

### sendMessage

- The sole function in `client.zig`(as per commit `de3b39f`)
- It takes in passed userClient and message that wants to be sent, then try to request to the server's IP with method POST.
- keep_alive is turned to false because every request should only be once and we do not want the request to hold on to the connection.
- redirect_buf and transfer_buf both has 1kb of fixed memory allocated. Which is I think enough for a simple messaging app MVP.
- duped const[] which is message passed into buf. then sent it to server
- after sending, wait for response from server and print it.
- discard body after reading it from response
- check if response status is ok if not raise "SendFailed"
