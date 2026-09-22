# Contributing

1. Create a focused branch.
2. Run `make clean test check-arch`.
3. Describe the printer model, connection type, macOS version, label size, and
   exact test performed.
4. Keep changes clean-room: never commit proprietary drivers, firmware,
   decompiled code, or captured user print data.

Bug reports should include filter stderr from the CUPS log where possible, but
must remove usernames, document titles, serial numbers, and other personal data.
