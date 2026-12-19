#pragma once

#include <windows.h>
#include <mmsystem.h>
#include <stdexcept>
#include <string>

// Single consumer. The sink borrows each PCM block only until it returns.
class Microphone {
    static constexpr unsigned count = 200; // 8 s, bounded even during a model flush
    struct Block {
        WAVEHDR header{};
        short samples[640]; // 40 ms at 16 kHz
    } ring[count]{};

    HANDLE event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    HWAVEIN device = nullptr;
    unsigned front = 0, prepared = 0;

    static void check(MMRESULT code) {
        if (code != MMSYSERR_NOERROR)
            throw std::runtime_error("麦克风不可用，请检查默认输入设备和麦克风权限（WinMM " +
                                     std::to_string(code) + "）");
    }

    void queue(WAVEHDR& h) {
        h.dwBytesRecorded = 0;
        check(waveInAddBuffer(device, &h, sizeof h));
    }

    void close() noexcept {
        if (!device) return;
        waveInReset(device);
        for (unsigned i = 0; i < prepared; ++i) waveInUnprepareHeader(device, &ring[i].header, sizeof(WAVEHDR));
        waveInClose(device);
        device = nullptr;
        front = prepared = 0;
    }

    template <class Sink> void consume(Sink& sink, bool recycle) {
        // Reset before checking WHDR_DONE, so no completion is lost in between.
        ResetEvent(event);
        for (unsigned i = 0; i < count; ++i) {
            auto& h = ring[front].header;
            if (!(h.dwFlags & WHDR_DONE)) break;
            if (h.dwBytesRecorded) sink(h.lpData, h.dwBytesRecorded);
            if (recycle) queue(h);
            front = (front + 1) % count;
        }
    }

  public:
    Microphone() {
        if (!event) throw std::runtime_error("无法创建录音事件");
    }
    Microphone(const Microphone&) = delete;
    Microphone& operator=(const Microphone&) = delete;
    ~Microphone() {
        close();
        CloseHandle(event);
    }

    HANDLE ready() const { return event; }

    void start() {
        if (device) throw std::runtime_error("录音已开始");
        WAVEFORMATEX fmt{WAVE_FORMAT_PCM, 1, 16000, 32000, 2, 16, 0};
        check(waveInOpen(&device, WAVE_MAPPER, &fmt, reinterpret_cast<DWORD_PTR>(event), 0, CALLBACK_EVENT));
        try {
            for (auto& b : ring) {
                auto& h = b.header;
                h = {};
                h.lpData = reinterpret_cast<char*>(b.samples);
                h.dwBufferLength = sizeof b.samples;
                check(waveInPrepareHeader(device, &h, sizeof h));
                ++prepared;
                queue(h);
            }
            ResetEvent(event);
            check(waveInStart(device));
        } catch (...) {
            close();
            throw;
        }
    }

    template <class Sink> void drain(Sink&& sink) {
        if (device) consume(sink, true);
    }

    template <class Sink> void finish(Sink&& sink) {
        if (!device) return;
        // Stop returns the partially filled block. Read it before reset.
        check(waveInStop(device));
        consume(sink, false);
        close();
    }
};
