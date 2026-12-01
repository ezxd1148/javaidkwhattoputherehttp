# DOCUMENTATION

## Architecture

RN server has no way to send back the updated messages to all the clients.

I am thinking of each client should have a file with their own unique id which is generated through zig std crypto random.

Each client's file should not be overwritten if the unique id file is still present. It is not secure but atleast it works for MVP i know.
