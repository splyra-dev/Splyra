//! require("Crypto") 模块：基于 Zig std.crypto 的零外部依赖加解密/哈希/编码模块
const std = @import("std");
const lua = @import("../head/luajit.zig");
const helpers = @import("helpers.zig");
const flate_codec = @import("../core/flate_codec.zig");

const allocator = std.heap.page_allocator;
const HEX_CHARS = "0123456789abcdef";

fn tryBytesOrNumber(L: ?*lua.lua_State, idx: c_int) ?helpers.ByteView {
    if (helpers.tryBytes(L, idx, allocator)) |bv| return bv;
    const abs_idx = if (idx < 0) lua.lua_gettop(L) + idx + 1 else idx;
    if (abs_idx > 0 and abs_idx <= lua.lua_gettop(L) and lua.lua_type(L, abs_idx) == lua.LUA_TNUMBER) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, abs_idx, &len);
        return .{ .data = if (ptr != null and len > 0) ptr[0..len] else "" };
    }
    return null;
}

fn checkTwoBytes(L: ?*lua.lua_State) struct { key: helpers.ByteView, data: helpers.ByteView } {
    const key = helpers.checkBytes(L, 1, allocator, true);
    const data = tryBytesOrNumber(L, 2) orelse {
        key.deinit(allocator);
        const tname = lua.lua_typename(L, lua.lua_type(L, 2));
        _ = lua.luaL_error(L, "bad argument #2 (bytes string, Java byte[], or ByteBuffer expected, got %s)", tname);
        unreachable;
    };
    return .{ .key = key, .data = data };
}

fn pushHexOrRaw(L: ?*lua.lua_State, bytes: []const u8, raw: bool) c_int {
    if (raw) {
        lua.lua_pushlstring(L, bytes.ptr, bytes.len);
        return 1;
    }
    var stack_hex: [256]u8 = undefined;
    if (bytes.len * 2 <= stack_hex.len) {
        for (bytes, 0..) |b, i| {
            stack_hex[i * 2] = HEX_CHARS[b >> 4];
            stack_hex[i * 2 + 1] = HEX_CHARS[b & 0x0f];
        }
        lua.lua_pushlstring(L, &stack_hex, bytes.len * 2);
        return 1;
    }
    const hex_buf = allocator.alloc(u8, bytes.len * 2) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(hex_buf);
    for (bytes, 0..) |b, i| {
        hex_buf[i * 2] = HEX_CHARS[b >> 4];
        hex_buf[i * 2 + 1] = HEX_CHARS[b & 0x0f];
    }
    lua.lua_pushlstring(L, hex_buf.ptr, hex_buf.len);
    return 1;
}

fn isRawArg(L: ?*lua.lua_State, idx: c_int) bool {
    return lua.lua_gettop(L) >= idx and lua.lua_toboolean(L, idx) != 0;
}

fn l_md5(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    var out: [std.crypto.hash.Md5.digest_length]u8 = undefined;
    std.crypto.hash.Md5.hash(data.data, &out, .{});
    return pushHexOrRaw(L, &out, isRawArg(L, 2));
}

fn l_sha1(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    var out: [std.crypto.hash.Sha1.digest_length]u8 = undefined;
    std.crypto.hash.Sha1.hash(data.data, &out, .{});
    return pushHexOrRaw(L, &out, isRawArg(L, 2));
}

fn l_sha256(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    var out: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data.data, &out, .{});
    return pushHexOrRaw(L, &out, isRawArg(L, 2));
}

fn l_sha512(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    var out: [std.crypto.hash.sha2.Sha512.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha512.hash(data.data, &out, .{});
    return pushHexOrRaw(L, &out, isRawArg(L, 2));
}

fn l_hmac_md5(L: ?*lua.lua_State) callconv(.c) c_int {
    const args = checkTwoBytes(L);
    defer args.key.deinit(allocator);
    defer args.data.deinit(allocator);
    const H = std.crypto.auth.hmac.Hmac(std.crypto.hash.Md5);
    var out: [H.mac_length]u8 = undefined;
    H.create(&out, args.data.data, args.key.data);
    return pushHexOrRaw(L, &out, isRawArg(L, 3));
}

fn l_hmac_sha1(L: ?*lua.lua_State) callconv(.c) c_int {
    const args = checkTwoBytes(L);
    defer args.key.deinit(allocator);
    defer args.data.deinit(allocator);
    const H = std.crypto.auth.hmac.Hmac(std.crypto.hash.Sha1);
    var out: [H.mac_length]u8 = undefined;
    H.create(&out, args.data.data, args.key.data);
    return pushHexOrRaw(L, &out, isRawArg(L, 3));
}

fn l_hmac_sha256(L: ?*lua.lua_State) callconv(.c) c_int {
    const args = checkTwoBytes(L);
    defer args.key.deinit(allocator);
    defer args.data.deinit(allocator);
    const H = std.crypto.auth.hmac.Hmac(std.crypto.hash.sha2.Sha256);
    var out: [H.mac_length]u8 = undefined;
    H.create(&out, args.data.data, args.key.data);
    return pushHexOrRaw(L, &out, isRawArg(L, 3));
}

fn l_crc32(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const crc = std.hash.Crc32.hash(data.data);
    lua.lua_pushnumber(L, @floatFromInt(crc));
    return 1;
}

fn l_hex_encode(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    return pushHexOrRaw(L, data.data, false);
}

fn hexNibble(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn l_hex_decode(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const hex = std.mem.trim(u8, data.data, " \t\r\n");
    if (hex.len % 2 != 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "hex length must be even");
        return 2;
    }
    const out = allocator.alloc(u8, hex.len / 2) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(out);

    var i: usize = 0;
    while (i < out.len) : (i += 1) {
        const hi = hexNibble(hex[i * 2]) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid hex character");
            return 2;
        };
        const lo = hexNibble(hex[i * 2 + 1]) orelse {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid hex character");
            return 2;
        };
        out[i] = (hi << 4) | lo;
    }
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

fn l_base64_encode(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const url_safe = isRawArg(L, 2);
    const enc = if (url_safe) std.base64.url_safe.Encoder else std.base64.standard.Encoder;
    const out_len = enc.calcSize(data.data.len);
    const buf = allocator.alloc(u8, out_len) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(buf);
    const res = enc.encode(buf, data.data);
    lua.lua_pushlstring(L, res.ptr, res.len);
    return 1;
}

fn l_base64_decode(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const b64 = std.mem.trim(u8, data.data, " \t\r\n");
    const url_safe = isRawArg(L, 2);
    const dec = if (!std.mem.endsWith(u8, b64, "=") and (b64.len % 4 != 0))
        (if (url_safe) std.base64.url_safe_no_pad.Decoder else std.base64.standard_no_pad.Decoder)
    else
        (if (url_safe) std.base64.url_safe.Decoder else std.base64.standard.Decoder);

    const out_len = dec.calcSizeForSlice(b64) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid base64 input");
        return 2;
    };
    const buf = allocator.alloc(u8, out_len) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(buf);
    dec.decode(buf, b64) catch {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "invalid base64 input");
        return 2;
    };
    lua.lua_pushlstring(L, buf.ptr, out_len);
    return 1;
}

fn l_random_bytes(L: ?*lua.lua_State) callconv(.c) c_int {
    const req = lua.luaL_checkinteger(L, 1);
    if (req < 0 or req > 65536) {
        return lua.luaL_error(L, "Crypto.randomBytes(len) requires 0 <= len <= 65536");
    }
    const n: usize = @intCast(req);
    if (n == 0) {
        lua.lua_pushlstring(L, "", 0);
        return 1;
    }
    const buf = allocator.alloc(u8, n) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(buf);

    var off: usize = 0;
    while (off < n) {
        const rc = std.os.linux.getrandom(buf[off..].ptr, n - off, 0);
        const err = std.os.linux.errno(rc);
        if (err == .SUCCESS) {
            if (rc == 0) break;
            off += rc;
        } else if (err == .INTR) {
            continue;
        } else {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "getrandom syscall failed");
            return 2;
        }
    }
    lua.lua_pushlstring(L, buf.ptr, off);
    return 1;
}

const AesMode = enum { cbc, ecb, ctr, gcm };

const AesOpts = struct {
    mode: AesMode = .cbc,
    iv: helpers.ByteView = .{ .data = "" },
    pkcs7: bool = true,
    aad: helpers.ByteView = .{ .data = "" },
    tag: helpers.ByteView = .{ .data = "" },

    pub fn deinit(self: AesOpts, alloc: std.mem.Allocator) void {
        self.iv.deinit(alloc);
        self.aad.deinit(alloc);
        self.tag.deinit(alloc);
    }
};

fn getOptString(L: ?*lua.lua_State, tbl_idx: c_int, key: [*:0]const u8) ?[]const u8 {
    lua.lua_getfield(L, tbl_idx, key);
    if (lua.lua_isstring(L, -1) != 0) {
        var len: usize = 0;
        const ptr = lua.lua_tolstring(L, -1, &len);
        const s = if (len > 0) ptr[0..len] else "";
        lua.lua_pop(L, 1);
        return s;
    }
    lua.lua_pop(L, 1);
    return null;
}

fn getOptBytes(L: ?*lua.lua_State, tbl_idx: c_int, key: [*:0]const u8) ?helpers.ByteView {
    lua.lua_getfield(L, tbl_idx, key);
    const res = helpers.tryBytes(L, -1, allocator);
    lua.lua_pop(L, 1);
    return res;
}

fn aesEncBlock(comptime key_bits: u16, key: []const u8, dst: *[16]u8, src: *const [16]u8) void {
    if (key_bits == 128) {
        const ctx = std.crypto.core.aes.Aes128.initEnc(key[0..16].*);
        ctx.encrypt(dst, src);
    } else {
        const ctx = std.crypto.core.aes.Aes256.initEnc(key[0..32].*);
        ctx.encrypt(dst, src);
    }
}

fn aesDecBlock(comptime key_bits: u16, key: []const u8, dst: *[16]u8, src: *const [16]u8) void {
    if (key_bits == 128) {
        const ctx = std.crypto.core.aes.Aes128.initDec(key[0..16].*);
        ctx.decrypt(dst, src);
    } else {
        const ctx = std.crypto.core.aes.Aes256.initDec(key[0..32].*);
        ctx.decrypt(dst, src);
    }
}

fn incCounterBe(ctr: *[16]u8) void {
    var i: usize = 16;
    while (i > 0) {
        i -= 1;
        ctr[i] +%= 1;
        if (ctr[i] != 0) break;
    }
}

fn aesEncryptWithBits(L: ?*lua.lua_State, comptime key_bits: u16, key: []const u8, plain: []const u8, opts: AesOpts) c_int {
    if (opts.mode == .gcm) {
        if (opts.iv.data.len != 12) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "AES-GCM requires 12-byte iv");
            return 2;
        }
        const out = allocator.alloc(u8, plain.len) catch return lua.luaL_error(L, "out of memory");
        defer allocator.free(out);
        var tag: [16]u8 = undefined;
        if (key_bits == 128) {
            std.crypto.aead.aes_gcm.Aes128Gcm.encrypt(out, &tag, plain, opts.aad.data, opts.iv.data[0..12].*, key[0..16].*);
        } else {
            std.crypto.aead.aes_gcm.Aes256Gcm.encrypt(out, &tag, plain, opts.aad.data, opts.iv.data[0..12].*, key[0..32].*);
        }
        lua.lua_pushlstring(L, out.ptr, out.len);
        lua.lua_pushlstring(L, &tag, 16);
        return 2;
    }

    if (opts.mode == .ctr) {
        if (opts.iv.data.len != 16) return lua.luaL_error(L, "AES-CTR requires 16-byte iv");
        const out = allocator.alloc(u8, plain.len) catch return lua.luaL_error(L, "out of memory");
        defer allocator.free(out);
        var ctr: [16]u8 = opts.iv.data[0..16].*;
        var off: usize = 0;
        while (off < plain.len) {
            var ks: [16]u8 = undefined;
            aesEncBlock(key_bits, key, &ks, &ctr);
            const chunk = @min(16, plain.len - off);
            for (0..chunk) |j| out[off + j] = plain[off + j] ^ ks[j];
            incCounterBe(&ctr);
            off += chunk;
        }
        lua.lua_pushlstring(L, out.ptr, out.len);
        return 1;
    }

    if (opts.mode == .cbc and opts.iv.data.len != 16) {
        return lua.luaL_error(L, "AES-CBC requires 16-byte iv");
    }
    if (!opts.pkcs7 and (plain.len % 16 != 0)) {
        return lua.luaL_error(L, "AES without padding requires plaintext multiple of 16 bytes");
    }

    const total_len = if (opts.pkcs7) ((plain.len / 16) + 1) * 16 else plain.len;
    const out = allocator.alloc(u8, total_len) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(out);

    var prev: [16]u8 = if (opts.mode == .cbc) opts.iv.data[0..16].* else @splat(0);
    const blocks = total_len / 16;
    const pad_val: u8 = @intCast(total_len - plain.len);

    for (0..blocks) |b| {
        var blk: [16]u8 = undefined;
        const base = b * 16;
        for (0..16) |j| {
            const p = if (base + j < plain.len) plain[base + j] else pad_val;
            blk[j] = if (opts.mode == .cbc) (p ^ prev[j]) else p;
        }
        var enc_blk: [16]u8 = undefined;
        aesEncBlock(key_bits, key, &enc_blk, &blk);
        @memcpy(out[base..][0..16], &enc_blk);
        if (opts.mode == .cbc) prev = enc_blk;
    }
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

fn aesDecryptWithBits(L: ?*lua.lua_State, comptime key_bits: u16, key: []const u8, cipher: []const u8, opts: AesOpts) c_int {
    if (opts.mode == .gcm) {
        if (opts.iv.data.len != 12) return lua.luaL_error(L, "AES-GCM requires 12-byte iv");
        if (opts.tag.data.len != 16) return lua.luaL_error(L, "AES-GCM decrypt requires 16-byte tag");
        const out = allocator.alloc(u8, cipher.len) catch return lua.luaL_error(L, "out of memory");
        defer allocator.free(out);
        const res = if (key_bits == 128)
            std.crypto.aead.aes_gcm.Aes128Gcm.decrypt(out, cipher, opts.tag.data[0..16].*, opts.aad.data, opts.iv.data[0..12].*, key[0..16].*)
        else
            std.crypto.aead.aes_gcm.Aes256Gcm.decrypt(out, cipher, opts.tag.data[0..16].*, opts.aad.data, opts.iv.data[0..12].*, key[0..32].*);
        res catch {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "AES-GCM authentication failed");
            return 2;
        };
        lua.lua_pushlstring(L, out.ptr, out.len);
        return 1;
    }

    if (opts.mode == .ctr) {
        return aesEncryptWithBits(L, key_bits, key, cipher, opts);
    }

    if (opts.mode == .cbc and opts.iv.data.len != 16) {
        return lua.luaL_error(L, "AES-CBC requires 16-byte iv");
    }
    if (cipher.len == 0 or cipher.len % 16 != 0) {
        lua.lua_pushnil(L);
        lua.lua_pushstring(L, "ciphertext length must be a non-zero multiple of 16 bytes");
        return 2;
    }

    const out = allocator.alloc(u8, cipher.len) catch return lua.luaL_error(L, "out of memory");
    defer allocator.free(out);

    var prev: [16]u8 = if (opts.mode == .cbc) opts.iv.data[0..16].* else @splat(0);
    const blocks = cipher.len / 16;
    for (0..blocks) |b| {
        const base = b * 16;
        const cblk: *const [16]u8 = @ptrCast(cipher[base..][0..16].ptr);
        var dblk: [16]u8 = undefined;
        aesDecBlock(key_bits, key, &dblk, cblk);
        if (opts.mode == .cbc) {
            for (0..16) |j| dblk[j] ^= prev[j];
            prev = cblk.*;
        }
        @memcpy(out[base..][0..16], &dblk);
    }

    var final_len = out.len;
    if (opts.pkcs7) {
        const pad = out[out.len - 1];
        if (pad == 0 or pad > 16 or pad > out.len) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid pkcs7 padding");
            return 2;
        }
        var bad: u8 = 0;
        for (out[out.len - pad ..]) |pv| bad |= (pv ^ pad);
        if (bad != 0) {
            lua.lua_pushnil(L);
            lua.lua_pushstring(L, "invalid pkcs7 padding");
            return 2;
        }
        final_len -= pad;
    }

    lua.lua_pushlstring(L, out.ptr, final_len);
    return 1;
}

fn validateAesArgsAndRun(L: ?*lua.lua_State, is_decrypt: bool) c_int {
    const args = checkTwoBytes(L);
    if (args.key.data.len != 16 and args.key.data.len != 32) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        return lua.luaL_error(L, "AES key must be 16 bytes (AES-128) or 32 bytes (AES-256)");
    }
    var opts = AesOpts{};
    if (lua.lua_gettop(L) >= 3 and lua.lua_istable(L, 3)) {
        if (getOptString(L, 3, "mode")) |m| {
            if (std.ascii.eqlIgnoreCase(m, "cbc")) {
                opts.mode = .cbc;
            } else if (std.ascii.eqlIgnoreCase(m, "ecb")) {
                opts.mode = .ecb;
            } else if (std.ascii.eqlIgnoreCase(m, "ctr")) {
                opts.mode = .ctr;
                opts.pkcs7 = false;
            } else if (std.ascii.eqlIgnoreCase(m, "gcm")) {
                opts.mode = .gcm;
                opts.pkcs7 = false;
            } else {
                args.key.deinit(allocator);
                args.data.deinit(allocator);
                opts.deinit(allocator);
                return lua.luaL_error(L, "unsupported AES mode (expected cbc|ecb|ctr|gcm)");
            }
        }
        if (getOptBytes(L, 3, "iv")) |iv| opts.iv = iv;
        if (getOptBytes(L, 3, "aad")) |aad| opts.aad = aad;
        if (getOptBytes(L, 3, "tag")) |tag| opts.tag = tag;
        if (getOptString(L, 3, "padding")) |p| {
            if (std.ascii.eqlIgnoreCase(p, "none") or std.ascii.eqlIgnoreCase(p, "nopadding")) {
                opts.pkcs7 = false;
            } else if (std.ascii.eqlIgnoreCase(p, "pkcs7") or std.ascii.eqlIgnoreCase(p, "pkcs5")) {
                opts.pkcs7 = true;
            } else {
                args.key.deinit(allocator);
                args.data.deinit(allocator);
                opts.deinit(allocator);
                return lua.luaL_error(L, "unsupported AES padding (expected pkcs7|none)");
            }
        }
    }

    // 在进入可能触发 luaL_error 的加解密分支前检查参数合法性并释放内存
    if (opts.mode == .gcm and opts.iv.data.len != 12) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        opts.deinit(allocator);
        return lua.luaL_error(L, "AES-GCM requires 12-byte iv");
    }
    if (is_decrypt and opts.mode == .gcm and opts.tag.data.len != 16) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        opts.deinit(allocator);
        return lua.luaL_error(L, "AES-GCM decrypt requires 16-byte tag");
    }
    if (opts.mode == .ctr and opts.iv.data.len != 16) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        opts.deinit(allocator);
        return lua.luaL_error(L, "AES-CTR requires 16-byte iv");
    }
    if (opts.mode == .cbc and opts.iv.data.len != 16) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        opts.deinit(allocator);
        return lua.luaL_error(L, "AES-CBC requires 16-byte iv");
    }
    if (!is_decrypt and (opts.mode == .cbc or opts.mode == .ecb) and !opts.pkcs7 and (args.data.data.len % 16 != 0)) {
        args.key.deinit(allocator);
        args.data.deinit(allocator);
        opts.deinit(allocator);
        return lua.luaL_error(L, "AES without padding requires plaintext multiple of 16 bytes");
    }

    defer args.key.deinit(allocator);
    defer args.data.deinit(allocator);
    defer opts.deinit(allocator);

    if (is_decrypt) {
        return switch (args.key.data.len) {
            16 => aesDecryptWithBits(L, 128, args.key.data, args.data.data, opts),
            32 => aesDecryptWithBits(L, 256, args.key.data, args.data.data, opts),
            else => unreachable,
        };
    }
    return switch (args.key.data.len) {
        16 => aesEncryptWithBits(L, 128, args.key.data, args.data.data, opts),
        32 => aesEncryptWithBits(L, 256, args.key.data, args.data.data, opts),
        else => unreachable,
    };
}

fn l_aes_encrypt(L: ?*lua.lua_State) callconv(.c) c_int {
    return validateAesArgsAndRun(L, false);
}

fn l_aes_decrypt(L: ?*lua.lua_State) callconv(.c) c_int {
    return validateAesArgsAndRun(L, true);
}

fn pushFlateError(L: ?*lua.lua_State, prefix: []const u8, err: anyerror) c_int {
    var buf: [160]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "{s}: {s}\x00", .{ prefix, @errorName(err) }) catch "compression failed\x00";
    lua.lua_pushnil(L);
    lua.lua_pushstring(L, @ptrCast(msg.ptr));
    return 2;
}

const DeflateOpts = struct {
    explicit: ?bool = null,
    level: i64 = 6,
};

fn parseDeflateOpts(L: ?*lua.lua_State, idx: c_int) DeflateOpts {
    var out = DeflateOpts{};
    if (lua.lua_gettop(L) < idx or lua.lua_isnil(L, idx)) return out;
    if (lua.lua_type(L, idx) == lua.LUA_TBOOLEAN) {
        out.explicit = lua.lua_toboolean(L, idx) != 0;
        return out;
    }
    if (lua.lua_istable(L, idx)) {
        lua.lua_getfield(L, idx, "raw");
        if (!lua.lua_isnil(L, -1)) {
            out.explicit = lua.lua_toboolean(L, -1) != 0;
        }
        lua.lua_pop(L, 1);

        lua.lua_getfield(L, idx, "level");
        if (lua.lua_isnumber(L, -1) != 0) {
            out.level = @intCast(lua.lua_tointeger(L, -1));
        }
        lua.lua_pop(L, 1);
    } else if (lua.lua_isnumber(L, idx) != 0) {
        out.level = @intCast(lua.lua_tointeger(L, idx));
    }
    return out;
}

fn l_gzip(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const level: i64 = if (lua.lua_gettop(L) >= 2 and !lua.lua_isnil(L, 2))
        @intCast(lua.luaL_checkinteger(L, 2))
    else
        6;
    const out = flate_codec.compressFlateAlloc(allocator, data.data, .gzip, level) catch |err| {
        return pushFlateError(L, "Crypto.gzip failed", err);
    };
    defer allocator.free(out);
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

fn l_gunzip(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const out = flate_codec.decompressFlateAlloc(allocator, data.data, .gzip, flate_codec.DEFAULT_MAX_DECOMPRESS_BYTES) catch |err| {
        return pushFlateError(L, "Crypto.gunzip failed", err);
    };
    defer allocator.free(out);
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

fn l_deflate(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const opts = parseDeflateOpts(L, 2);
    const container: std.compress.flate.Container = if (opts.explicit == true) .raw else .zlib;
    const out = flate_codec.compressFlateAlloc(allocator, data.data, container, opts.level) catch |err| {
        return pushFlateError(L, "Crypto.deflate failed", err);
    };
    defer allocator.free(out);
    lua.lua_pushlstring(L, out.ptr, out.len);
    return 1;
}

fn l_inflate(L: ?*lua.lua_State) callconv(.c) c_int {
    const data = helpers.checkBytes(L, 1, allocator, true);
    defer data.deinit(allocator);
    const opts = parseDeflateOpts(L, 2);
    const out = if (opts.explicit) |raw|
        flate_codec.decompressFlateAlloc(allocator, data.data, if (raw) .raw else .zlib, flate_codec.DEFAULT_MAX_DECOMPRESS_BYTES)
    else
        flate_codec.inflateAutoAlloc(allocator, data.data, flate_codec.DEFAULT_MAX_DECOMPRESS_BYTES);
    const bytes = out catch |err| {
        return pushFlateError(L, "Crypto.inflate failed", err);
    };
    defer allocator.free(bytes);
    lua.lua_pushlstring(L, bytes.ptr, bytes.len);
    return 1;
}

pub fn luaopen_crypto(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.lua_createtable(L, 0, 24);
    const t = lua.lua_gettop(L);

    const reg = struct {
        fn add(state: ?*lua.lua_State, tbl: c_int, name: [*:0]const u8, f: lua.lua_CFunction) void {
            lua.lua_pushcfunction(state, f);
            lua.lua_setfield(state, tbl, name);
        }
    };

    reg.add(L, t, "md5", l_md5);
    reg.add(L, t, "sha1", l_sha1);
    reg.add(L, t, "sha256", l_sha256);
    reg.add(L, t, "sha512", l_sha512);
    reg.add(L, t, "hmacMd5", l_hmac_md5);
    reg.add(L, t, "hmacSha1", l_hmac_sha1);
    reg.add(L, t, "hmacSha256", l_hmac_sha256);
    reg.add(L, t, "crc32", l_crc32);
    reg.add(L, t, "hexEncode", l_hex_encode);
    reg.add(L, t, "hexDecode", l_hex_decode);
    reg.add(L, t, "base64Encode", l_base64_encode);
    reg.add(L, t, "base64Decode", l_base64_decode);
    reg.add(L, t, "randomBytes", l_random_bytes);
    reg.add(L, t, "aesEncrypt", l_aes_encrypt);
    reg.add(L, t, "aesDecrypt", l_aes_decrypt);
    reg.add(L, t, "gzip", l_gzip);
    reg.add(L, t, "gunzip", l_gunzip);
    reg.add(L, t, "deflate", l_deflate);
    reg.add(L, t, "inflate", l_inflate);

    return 1;
}

pub fn register(L: ?*lua.lua_State) void {
    helpers.preloadModule(L, "Crypto", luaopen_crypto);
}
