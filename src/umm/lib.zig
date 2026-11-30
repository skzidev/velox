// This code has been altered from the original source. The original code can be found here: https://github.com/ZigEmbeddedGroup/umm-zig

const std = @import("std");
const assert = std.debug.assert;
const testing = @import("test_assert");
const test_allocator = @import("test_allocator");

pub const Config = struct {
    block_body_size: usize = 8,
    block_selection_method: enum {
        best_fit,
        first_fit,
    } = .best_fit,
    debug_logging: bool = false,
};

const logger = std.log.scoped(.umm);

pub fn UmmAllocator(comptime config: Config) type {
    comptime assert(config.block_body_size >= 8);
    comptime assert(config.block_body_size % @alignOf(u32) == 0);

    return struct {
        heap: []Block.Storage,

        const Self = @This();

        pub fn init(buf: []u8) !Self {
            if (!std.mem.isAligned(@intFromPtr(buf.ptr), @alignOf(Block.Storage)))
                return error.MisalignedBuffer;

            const heap_len = buf.len / @sizeOf(Block.Storage);
            if (heap_len < 3)
                return error.BufferTooSmall;
            if (heap_len > Block.BlockNumberMask)
                return error.BufferTooBig;

            const self = Self{
                .heap = @as([*]Block.Storage, @ptrCast(@alignCast(buf.ptr)))[0..heap_len],
            };

            @memset(buf, 0);

            const first_block = get_block(0);
            const first_block_storage = first_block.get_storage(&self);

            const second_block = get_block(1);
            const second_block_storage = second_block.get_storage(&self);

            const last_block = self.get_last_block();
            const last_block_storage = last_block.get_storage(&self);

            first_block_storage.set_prev(last_block);
            first_block_storage.set_next(second_block, true);
            first_block_storage.set_free_prev(second_block);
            first_block_storage.set_free_next(second_block);

            second_block_storage.set_next(last_block, true);

            last_block_storage.set_prev(second_block);

            return self;
        }
        pub const Check = enum { ok, leak, fragmented };

        /// This function can be called to check if the heap ended up fragmented or
        /// if there were leaks
        pub fn deinit(self: *Self) Check {
            const first_block = Block.first;
            const last_block = self.get_last_block();

            var blocks_count: usize = 0;
            var total_free_count: usize = 1; // add one for the last block which is not marked as free

            var current_block = get_block(0);

            while (true) {
                blocks_count += 1;
                const next_block = current_block.next(self);

                const block_size = if (current_block == last_block) 1 else @backingInt(next_block) - @backingInt(current_block);

                if (current_block.get_storage(self).is_free())
                    total_free_count += block_size;

                current_block = next_block;
                if (current_block == first_block) break;
            }

            if (total_free_count != self.heap.len)
                return .leak;

            if (blocks_count != 3)
                return .fragmented;

            return .ok;
        }

        pub fn allocator(self: *Self) std.mem.Allocator {
            return .{
                .ptr = self,
                .vtable = &.{
                    .alloc = alloc,
                    .resize = resize,
                    .remap = remap,
                    .free = free,
                },
            };
        }

        const PaddingMarker: u32 = 0x80000000;
        const PaddingValueMask: u32 = 0x7fffffff;

        fn alignmentPadding(addr: usize, alignment: std.mem.Alignment) usize {
            const mask = alignment.toByteUnits() - 1;
            return (0 -% addr) & mask;
        }

        fn writePadding(addr: usize, padding: usize) void {
            assert(std.mem.isAligned(addr - 4, @alignOf(u32)));
            const slot: *align(4) u32 = @ptrFromInt(addr - 4);
            slot.* = PaddingMarker | @as(u32, @intCast(padding));
        }

        fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
            _ = ret_addr;
            if (len == 0)
                return @ptrFromInt(alignment.toByteUnits());

            const self: *Self = @ptrCast(@alignCast(ctx));

            var best_block: Block = .first;
            var best_size: usize = std.math.maxInt(usize);
            var best_adjusted_addr: usize = 0;
            var best_padding: usize = 0;
            var best_target_blocks_count: usize = 0;

            var current = get_block(0).free_next(self);

            loop: while (current != .first) {
                const next_block = current.next(self);
                const blocks_count: usize = @intCast(@backingInt(next_block) - @backingInt(current));

                if (config.debug_logging)
                    logger.debug("Looking at block {d} size {d}", .{ @backingInt(current), blocks_count });

                const current_storage = current.get_storage(self);
                const addr = @intFromPtr(&current_storage.body.data);
                const padding = alignmentPadding(addr, alignment);
                if (padding > PaddingValueMask) continue;

                const padded_len = std.math.add(usize, padding, len) catch continue;
                const target_blocks_count = Block.calculate_number_of_blocks(padded_len);

                switch (config.block_selection_method) {
                    .best_fit => {
                        if ((blocks_count >= target_blocks_count) and (blocks_count < best_size)) {
                            best_block = current;
                            best_size = blocks_count;
                            best_adjusted_addr = addr + padding;
                            best_padding = padding;
                            best_target_blocks_count = target_blocks_count;
                        }
                    },
                    .first_fit => {
                        if (blocks_count >= target_blocks_count) {
                            best_block = current;
                            best_size = blocks_count;
                            best_adjusted_addr = addr + padding;
                            best_padding = padding;
                            best_target_blocks_count = target_blocks_count;
                            break :loop;
                        }
                    },
                }

                if (best_size == best_target_blocks_count)
                    break :loop;

                current = current.free_next(self);
            }

            if (best_block == .first or best_block == self.get_last_block())
                return null;

            if (config.debug_logging)
                logger.debug("Found block {d} with size {d}", .{ @backingInt(best_block), best_size });

            const best_block_storage = best_block.get_storage(self);
            if (best_size == best_target_blocks_count) {
                if (config.debug_logging)
                    logger.debug("Allocating {d} blocks starting at {d} - exact", .{ best_target_blocks_count, @backingInt(best_block) });
                best_block_storage.disconnect_from_freelist(self);
                best_block_storage.set_next(best_block_storage.next(), false);
            } else {
                if (config.debug_logging)
                    logger.debug("Allocating {d} blocks starting at {d} - splitting", .{ best_target_blocks_count, @backingInt(best_block) });

                const new_block = best_block_storage.split(best_block, self, best_target_blocks_count);
                const new_block_storage = new_block.get_storage(self);

                best_block_storage.free_prev().get_storage(self).set_free_next(new_block);
                new_block_storage.set_free_prev(best_block_storage.free_prev());

                best_block_storage.free_next().get_storage(self).set_free_prev(new_block);
                new_block_storage.set_free_next(best_block_storage.free_next());

                best_block_storage.set_next(best_block_storage.next(), false);
            }

            if (best_padding != 0)
                writePadding(best_adjusted_addr, best_padding);

            return @ptrFromInt(best_adjusted_addr);
        }

        fn resize(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
            const self: *Self = @ptrCast(@alignCast(ctx));
            _ = self;
            _ = buf;
            _ = alignment;
            _ = new_len;
            _ = ret_addr;
            return false;
        }

        fn remap(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
            _ = ctx;
            _ = buf;
            _ = alignment;
            _ = new_len;
            _ = ret_addr;
            return null;
        }

        fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
            _ = alignment;
            _ = ret_addr;
            const self: *Self = @ptrCast(@alignCast(ctx));

            const addr = @intFromPtr(buf.ptr);
            assert(addr >= 4);
            const marker = @as(*align(4) const u32, @ptrFromInt(addr - 4)).*;
            const padding: usize = if (marker & PaddingMarker != 0)
                @intCast(marker & PaddingValueMask)
            else
                0;

            const block_addr = addr - @offsetOf(Block.Storage, "body") - padding;
            const heap_addr = @intFromPtr(self.heap.ptr);
            assert(block_addr >= heap_addr);
            assert((block_addr - heap_addr) % @sizeOf(Block.Storage) == 0);

            const block = get_block(@intCast((block_addr - heap_addr) / @sizeOf(Block.Storage)));
            const block_storage = block.get_storage(self);

            assert(!block_storage.is_free());

            if (config.debug_logging)
                logger.debug("Freeing block {d}", .{@backingInt(block)});

            block_storage.assimilate_up(block, self);

            const prev_block = block_storage.prev();
            if (prev_block != Block.first and prev_block.get_storage(self).is_free()) {
                block_storage.assimilate_down(self, true);
            } else {
                if (config.debug_logging)
                    logger.debug("Adding block to head of free list", .{});

                const first = Block.first;
                const first_storage = first.get_storage(self);

                const first_next = first_storage.free_next();
                const first_next_storage = first_next.get_storage(self);

                first_next_storage.set_free_prev(block);
                block_storage.set_free_next(first_next);

                block_storage.set_free_prev(first);
                first_storage.set_free_next(block);

                block_storage.set_next(block_storage.next(), true);
            }
        }

        inline fn get_block(index: BlockIndexType) Block {
            return @fromBackingInt(@intCast(index));
        }

        fn get_last_block(self: *const Self) Block {
            return get_block(@intCast(self.heap.len - 1));
        }

        const BlockIndexType = u32;
        const Block = enum(BlockIndexType) {
            first = 0,
            _,

            const FreeListMask: BlockIndexType = 0x80000000;
            const BlockNumberMask: BlockIndexType = 0x7fffffff;

            const Storage = extern struct {
                const PointerPair = extern struct {
                    next: Block,
                    prev: Block,
                };

                const Header = extern union {
                    used: PointerPair,
                };

                const Body = extern union {
                    free: PointerPair,
                    data: [(config.block_body_size - @sizeOf(Header))]u8,
                };

                header: Header,
                body: Body,

                fn is_free(self: *const Storage) bool {
                    return @backingInt(self.header.used.next) & FreeListMask == FreeListMask;
                }

                fn next(self: *const Storage) Block {
                    return @fromBackingInt(@intCast(@as(BlockIndexType, @backingInt(self.header.used.next) & BlockNumberMask)));
                }

                fn set_next(self: *Storage, next_: Block, free_: bool) void {
                    self.header.used.next = if (free_) next_.get_marked_as_free() else next_.get_marked_as_used();
                }

                fn set_next_raw(self: *Storage, next_: Block) void {
                    self.header.used.next = next_;
                }

                fn prev(self: *const Storage) Block {
                    return @fromBackingInt(@intCast(@as(BlockIndexType, @backingInt(self.header.used.prev) & BlockNumberMask)));
                }

                fn set_prev(self: *Storage, prev_: Block) void {
                    self.header.used.prev = prev_;
                }

                fn free_next(self: *const Storage) Block {
                    assert(self.is_free());
                    return self.body.free.next;
                }

                fn set_free_next(self: *Storage, next_: Block) void {
                    self.body.free.next = next_;
                }

                fn free_prev(self: *const Storage) Block {
                    assert(self.is_free());
                    return self.body.free.prev;
                }

                fn set_free_prev(self: *Storage, prev_: Block) void {
                    self.body.free.prev = prev_;
                }

                inline fn split(self: *Storage, self_block: Block, umm: *Self, blocks: usize) Block {
                    const self_index: usize = @backingInt(self_block);
                    const next_index: usize = @backingInt(self.next());
                    const new_index = std.math.add(usize, self_index, blocks) catch unreachable;
                    assert(new_index <= next_index);

                    const new_block = get_block(@intCast(new_index));
                    const new_block_storage = new_block.get_storage(umm);

                    new_block_storage.set_next(self.next(), true);
                    new_block_storage.set_prev(self_block);

                    self.next().get_storage(umm).set_prev(new_block);
                    self.set_next(new_block, true);

                    return new_block;
                }

                inline fn disconnect_from_freelist(self: *Storage, umm: *const Self) void {
                    const prev_block = self.free_prev();
                    const prev_storage = prev_block.get_storage(umm);

                    const next_block = self.free_next();
                    const next_storage = next_block.get_storage(umm);

                    prev_storage.set_free_next(next_block);
                    next_storage.set_free_prev(prev_block);
                }

                inline fn assimilate_up(self: *Storage, self_block: Block, umm: *const Self) void {
                    const next_block = self.next();
                    const next_block_storage = next_block.get_storage(umm);

                    if (next_block_storage.is_free()) {
                        if (config.debug_logging)
                            logger.debug("Assimilate up to next block, which is FREE", .{});

                        next_block_storage.disconnect_from_freelist(umm);

                        const next_next_block = next_block_storage.next();
                        const next_next_block_storage = next_next_block.get_storage(umm);
                        next_next_block_storage.set_prev(self_block);
                        self.set_next_raw(next_next_block);
                    }
                }

                fn assimilate_down(self: *Storage, umm: *const Self, as_free: bool) void {
                    const prev_block = self.prev();
                    const prev_block_storage = prev_block.get_storage(umm);

                    const next_block = self.next();
                    const next_block_storage = next_block.get_storage(umm);

                    prev_block_storage.set_next(self.next(), as_free);
                    next_block_storage.set_prev(self.prev());
                }
            };

            fn get_storage(self: Block, umm: *const Self) *Storage {
                return &umm.heap[@backingInt(self)];
            }

            fn calculate_number_of_blocks(size: usize) usize {
                if (size <= @sizeOf(Storage.Body))
                    return 1;

                const temp = size - @sizeOf(Storage.Body);
                const blocks = 2 + temp / @sizeOf(Storage);

                return @min(blocks, Block.BlockNumberMask);
            }

            fn next(self: Block, umm: *const Self) Block {
                return self.get_storage(umm).next();
            }

            fn free_next(self: Block, umm: *const Self) Block {
                const storage = self.get_storage(umm);
                return storage.free_next();
            }

            fn free_prev(self: Block, umm: *const Self) Block {
                const storage = self.get_storage(umm);
                return storage.free_prev();
            }

            fn get_marked_as_free(self: Block) Block {
                return @fromBackingInt(@intCast(@as(BlockIndexType, @backingInt(self) | FreeListMask)));
            }

            fn get_marked_as_used(self: Block) Block {
                return @fromBackingInt(@intCast(@as(BlockIndexType, @backingInt(self) & BlockNumberMask)));
            }
        };
    };
}
const FreeOrder = enum {
    normal,
    reversed,
    random,
};

// Storage pool used by the heap tests. Kept in `.bss` (static) rather than on
// the task stack because it is far larger than the default VEX V5 task stack
// (4 KiB); a 256 KiB stack local would overflow it. Tests run serially, so all
// the heap tests share this one pool safely (each `Umm.init` fully reinitializes
// it and `deinit` runs before the next test starts).
var test_pool: [std.math.maxInt(u15) * 8]u8 align(16) = undefined;

fn umm_test_type(comptime T: type, comptime free_order: FreeOrder) !void {
    const Umm = UmmAllocator(.{});
    var umm = try Umm.init(&test_pool);
    defer {
        const check = umm.deinit();
        testing.expectEqual(.ok, check) catch @panic("deinit check failed");
    }
    const allocator = umm.allocator();

    const gpa = test_allocator.allocator();
    var list = std.ArrayList(*T).empty;
    defer list.deinit(gpa);

    var i: usize = 0;
    while (i < 1024) : (i += 1) {
        const ptr = try allocator.create(T);
        @memset(std.mem.asBytes(ptr), 0x41);
        try list.append(gpa, ptr);
    }

    switch (free_order) {
        .normal => {
            for (list.items) |ptr| {
                try testing.expect(std.mem.allEqual(u8, std.mem.asBytes(ptr), 0x41));
                allocator.destroy(ptr);
            }
        },
        .reversed => {
            while (list.pop()) |ptr| {
                try testing.expect(std.mem.allEqual(u8, std.mem.asBytes(ptr), 0x41));
                allocator.destroy(ptr);
            }
        },
        .random => {
            var ascon = std.Random.Ascon.init(@as([32]u8, @splat(0x42)));
            const rand = ascon.random();

            while (list.getLastOrNull()) |_| {
                const ptr = list.swapRemove(rand.intRangeAtMost(usize, 0, list.items.len - 1));
                try testing.expect(std.mem.allEqual(u8, std.mem.asBytes(ptr), 0x41));
                allocator.destroy(ptr);
            }
        },
    }
}

test "free_u16_in_same_order" {
    try umm_test_type(u16, .normal);
}
test "free_u16_in_reverse" {
    try umm_test_type(u16, .reversed);
}
test "free_u16_randomly" {
    try umm_test_type(u16, .random);
}

test "free_u32_in_same_order" {
    try umm_test_type(u32, .normal);
}
test "free_u32_in_reverse" {
    try umm_test_type(u32, .reversed);
}
test "free_u32_randomly" {
    try umm_test_type(u32, .random);
}

test "free_u64_in_same_order" {
    try umm_test_type(u64, .normal);
}
test "free_u64_in_reverse" {
    try umm_test_type(u64, .reversed);
}
test "free_u64_randomly" {
    try umm_test_type(u64, .random);
}

const Foo = struct {
    a: []u8,
    b: u32,
    c: u64,
};
test "free_structs_in_order" {
    try umm_test_type(Foo, .normal);
}
test "free_structs_in_reverse" {
    try umm_test_type(Foo, .reversed);
}
test "free_structs_randomly" {
    try umm_test_type(Foo, .random);
}

fn umm_test_random_size(comptime free_order: FreeOrder) !void {
    const Umm = UmmAllocator(.{});
    var umm = try Umm.init(&test_pool);
    defer {
        const check = umm.deinit();
        testing.expectEqual(.ok, check) catch @panic("deinit check failed");
    }
    const allocator = umm.allocator();

    const gpa = test_allocator.allocator();
    var list = std.ArrayList([]u8).empty;
    defer list.deinit(gpa);

    var ascon = std.Random.Ascon.init(@as([32]u8, @splat(0x42)));
    const rand = ascon.random();

    var i: usize = 0;
    while (i < 256) : (i += 1) {
        const size = rand.intRangeLessThanBiased(usize, 0, 1024);
        const ptr = try allocator.alloc(u8, size);
        @memset(ptr, 0x41);
        try list.append(gpa, ptr);
    }

    switch (free_order) {
        .normal => {
            for (list.items) |ptr| {
                try testing.expect(std.mem.allEqual(u8, ptr, 0x41));
                allocator.free(ptr);
            }
        },
        .reversed => {
            while (list.pop()) |ptr| {
                try testing.expect(std.mem.allEqual(u8, ptr, 0x41));
                allocator.free(ptr);
            }
        },
        .random => {
            while (list.getLastOrNull()) |_| {
                const ptr = list.swapRemove(rand.intRangeAtMost(usize, 0, list.items.len - 1));
                try testing.expect(std.mem.allEqual(u8, ptr, 0x41));
                allocator.free(ptr);
            }
        },
    }
}

test "free_random_allocations_in_order" {
    try umm_test_random_size(.normal);
}
test "free_random_allocations_in_reverse" {
    try umm_test_random_size(.reversed);
}
test "free_random_allocations_randomly" {
    try umm_test_random_size(.random);
}

test "init validates buffer size and alignment" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [4 * @sizeOf(Storage)]u8 align(16) = undefined;
    try testing.expectError(error.MisalignedBuffer, Umm.init(buf[1..]));
    try testing.expectError(error.BufferTooSmall, Umm.init(buf[0 .. 2 * @sizeOf(Storage)]));

    var umm = try Umm.init(&buf);
    try testing.expectEqual(.ok, umm.deinit());
}

test "exact fit allocation can be freed" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [4 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);
    const allocator = umm.allocator();

    const memory = try allocator.alloc(u8, 16);
    allocator.free(memory);

    try testing.expectEqual(.ok, umm.deinit());
}

test "zero length allocations do not consume blocks" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [4 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);
    const allocator = umm.allocator();

    inline for (.{ 1, 16, 64 }) |alignment_bytes| {
        const memory = try allocator.alignedAlloc(u8, .fromByteUnits(alignment_bytes), 0);
        allocator.free(memory);
    }

    const memory = try allocator.alloc(u8, 16);
    allocator.free(memory);

    try testing.expectEqual(.ok, umm.deinit());
}

test "aligned allocations round-trip through free" {
    const Umm = UmmAllocator(.{});
    var umm = try Umm.init(&test_pool);
    const allocator = umm.allocator();

    inline for (.{ 1, 2, 4, 8, 16, 32, 64, 128 }) |alignment_bytes| {
        const memory = try allocator.alignedAlloc(u8, .fromByteUnits(alignment_bytes), alignment_bytes + 3);
        try testing.expect(std.mem.isAligned(@intFromPtr(memory.ptr), alignment_bytes));
        @memset(memory, 0x41);
        allocator.free(memory);
    }

    try testing.expectEqual(.ok, umm.deinit());
}

test "best fit uses target size of selected block" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [12 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);
    const allocator = umm.allocator();

    var allocations: [10]*u64 = undefined;
    for (&allocations) |*slot| slot.* = try allocator.create(u64);

    allocator.destroy(allocations[2]);
    allocator.destroy(allocations[3]);
    allocator.destroy(allocations[5]);
    allocator.destroy(allocations[6]);
    allocator.destroy(allocations[7]);
    allocator.destroy(allocations[8]);

    const memory = try allocator.alignedAlloc(u8, .@"32", 8);
    try testing.expect(std.mem.isAligned(@intFromPtr(memory.ptr), 32));
    allocator.free(memory);

    for (allocations, 0..) |ptr, idx| {
        if (idx == 2 or idx == 3 or (idx >= 5 and idx <= 8)) continue;
        allocator.destroy(ptr);
    }

    try testing.expectEqual(.ok, umm.deinit());
}

test "first fit reuses the free list head" {
    const Umm = UmmAllocator(.{ .block_selection_method = .first_fit });
    const Storage = Umm.Block.Storage;

    var buf: [12 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);
    const allocator = umm.allocator();

    const first = try allocator.alloc(u8, 24);
    const second = try allocator.alloc(u8, 8);
    const third = try allocator.alloc(u8, 8);
    const fourth = try allocator.alloc(u8, 8);

    allocator.free(third);
    allocator.free(first);

    const reused = try allocator.alloc(u8, 8);
    try testing.expectEqual(first.ptr, reused.ptr);

    allocator.free(second);
    allocator.free(fourth);
    allocator.free(reused);

    try testing.expectEqual(.ok, umm.deinit());
}

test "resize and remap are unsupported" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [6 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);
    const allocator = umm.allocator();

    const memory = try allocator.alloc(u8, 16);
    try testing.expect(!allocator.resize(memory, 32));
    try testing.expect(allocator.remap(memory, 32) == null);
    allocator.free(memory);

    try testing.expectEqual(.ok, umm.deinit());
}

test "deinit detects leaks" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [6 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);

    _ = try umm.allocator().alloc(u8, 8);
    try testing.expectEqual(.leak, umm.deinit());
}

test "deinit detects fragmentation" {
    const Umm = UmmAllocator(.{});
    const Storage = Umm.Block.Storage;

    var buf: [6 * @sizeOf(Storage)]u8 align(16) = undefined;
    var umm = try Umm.init(&buf);

    const block: Umm.Block = @fromBackingInt(@intCast(1));
    _ = block.get_storage(&umm).split(block, &umm, 2);

    try testing.expectEqual(.fragmented, umm.deinit());
}
