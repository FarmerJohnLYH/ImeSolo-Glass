#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <algorithm>

// RIFF permits extra metadata chunks, odd-sized chunk padding and extended fmt chunks.
template <class Sink> void streamWav(FILE* file, Sink&& sink) {
    auto read = [&](void* buf, size_t n) {
        if (std::fread(buf, 1, n, file) != n) throw std::runtime_error("WAV 文件不完整");
    };
    auto tag = [&](const char* expected) {
        char s[4];
        read(s, 4);
        return std::memcmp(s, expected, 4) == 0;
    };
    auto u32 = [&]() {
        uint32_t n;
        read(&n, 4);
        return n;
    };
    if (!tag("RIFF")) throw std::runtime_error("需要 RIFF WAV");
    uint32_t left = u32();
    if (!tag("WAVE") || left < 4) throw std::runtime_error("缺少 WAVE 标识");
    if (std::fseek(file, 0, SEEK_END) || std::ftell(file) < static_cast<int64_t>(left) + 8 ||
        std::fseek(file, 12, SEEK_SET))
        throw std::runtime_error("RIFF 声明长度超过实际文件");
    left -= 4;
    bool pcm = false;
    while (left >= 8) {
        char id[4];
        read(id, 4);
        uint32_t n = u32();
        left -= 8;
        if (n > left || n > 0x7ffffff0u || n + (n & 1) > left) throw std::runtime_error("WAV 数据长度错误");
        left -= n + (n & 1);
        if (!std::memcmp(id, "fmt ", 4)) {
            uint16_t f[8];
            if (n < sizeof f) throw std::runtime_error("WAV 格式错误");
            read(f, sizeof f);
            if (f[0] != 1 || f[1] != 1 || f[2] != 16000 || f[3] || f[6] != 2 || f[7] != 16)
                throw std::runtime_error("请使用 16 kHz 单声道 16 位 PCM WAV");
            pcm = true;
            n -= sizeof f;
        } else if (!std::memcmp(id, "data", 4)) {
            if (!pcm || !n || n % 2) throw std::runtime_error("WAV 音频数据无效");
            short block[640];
            while (n) {
                const auto size = (std::min)(n, uint32_t(sizeof block));
                read(block, size);
                sink(block, size);
                n -= size;
            }
            return;
        }
        if (std::fseek(file, long(n + (n & 1)), SEEK_CUR)) break;
    }
    throw std::runtime_error("未找到音频数据");
}
