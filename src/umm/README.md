# velox-umm

This is a fork of [umm-zig](https://github.com/ZigEmbeddedGroup/umm-zig) that works with Zig 0.17. It was initially developed and published by the Zig Embedded Group.
It's a memory allocator designed for targets with limited RAM. Velox installs it as the default backing allocator by defining `os.heap.page_allocator` in the boot module.

Supported alignments are powers of two up to the heap size. In-place `resize` and `remap` are not implemented and always report failure.

> [!NOTE]
> The original Zlib license for `umm-zig` is kept in [LICENSE](./LICENSE).
