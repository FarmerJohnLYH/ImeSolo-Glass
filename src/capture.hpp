#pragma once

#include <windows.h>
#include <mmsystem.h>
#include <mutex>
#include <stdexcept>
#include <string>
#include <utility>

// Single consumer. The UI may cut the capture at any time, including while the
// consumer is blocked loading the model or borrowing a block in a slow sink.
class Microphone {
    static constexpr unsigned count = 200; // 8 s, bounded even during a model flush
    struct Block {
        WAVEHDR header{};
        unsigned tailBytes = 0;
        short samples[640]; // 40 ms at 16 kHz
    } ring[count]{};

    std::mutex gate;
    HANDLE event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    HWAVEIN device = nullptr;
    unsigned front = 0, prepared = 0;
    MMRESULT stopResult = MMSYSERR_NOERROR;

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
        prepared = 0;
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

    void start() { start([] { return false; }); }

    template <class Stopped> bool start(Stopped stopped) {
        std::lock_guard<std::mutex> guard(gate);
        if (device) throw std::runtime_error("录音已开始");
        if (stopped()) return false;
        front = 0;
        stopResult = MMSYSERR_NOERROR;
        WAVEFORMATEX fmt{WAVE_FORMAT_PCM, 1, 16000, 32000, 2, 16, 0};
        check(waveInOpen(&device, WAVE_MAPPER, &fmt, reinterpret_cast<DWORD_PTR>(event), 0, CALLBACK_EVENT));
        try {
            for (auto& b : ring) {
                b.tailBytes = 0;
                auto& h = b.header;
                h = {};
                h.lpData = reinterpret_cast<char*>(b.samples);
                h.dwBufferLength = sizeof b.samples;
                check(waveInPrepareHeader(device, &h, sizeof h));
                ++prepared;
                queue(h);
            }
            ResetEvent(event);
            // Stop may have arrived while the driver prepared the ring.
            if (stopped()) {
                close();
                return false;
            }
            check(waveInStart(device));
            return true;
        } catch (...) {
            close();
            throw;
        }
    }

    template <class Sink> void drain(Sink&& sink) {
        // Reset before checking WHDR_DONE, so no completion is lost in between.
        ResetEvent(event);
        std::unique_lock<std::mutex> guard(gate);
        for (unsigned i = 0; device && i < count; ++i) {
            auto& b = ring[front];
            auto& h = b.header;
            if (!(h.dwFlags & WHDR_DONE)) break;
            // Claim this block before unlocking. cut() must neither duplicate
            // it in the tail nor wait for the recognizer to finish reading it.
            const auto bytes = std::exchange(h.dwBytesRecorded, 0);
            front = (front + 1) % count;
            guard.unlock();
            if (bytes) sink(b.samples, bytes);
            guard.lock();
            if (device) queue(h);
        }
    }

    void cut() noexcept {
        std::lock_guard<std::mutex> guard(gate);
        if (!device) return;
        // Stop returns the partial block. Save only completed lengths before
        // reset returns empty buffers and unprepare clears the header flags.
        stopResult = waveInStop(device);
        for (auto& b : ring)
            b.tailBytes = (b.header.dwFlags & WHDR_DONE) ? b.header.dwBytesRecorded : 0;
        close();
    }

    template <class Sink> void finish(Sink&& sink) {
        cut();
        // The device is closed. Only the consumer owns the frozen ring now.
        for (unsigned i = 0; i < count; ++i) {
            auto& b = ring[(front + i) % count];
            if (auto bytes = std::exchange(b.tailBytes, 0)) sink(b.samples, bytes);
        }
        check(std::exchange(stopResult, MMSYSERR_NOERROR));
    }
};
