#pragma once
#ifndef IMESOLO_WORKER_TEST
#include "session_cache.hpp"
#endif
#include "capture.hpp"
#include <thread>
#include <atomic>
#include <memory>
#include <mutex>
#include <utility>

struct Worker {
    enum { started = WM_APP + 10, draft, done, error };
    static constexpr UINT level=WM_APP+20;
    HWND hwnd = nullptr;
    HANDLE start = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    HANDLE stop = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    std::atomic<bool> quit{false}, cancel{false};
    std::thread thread;
#ifndef IMESOLO_WAV_TEST
    // Created once before the worker thread, valid until after its join.
    std::unique_ptr<Microphone> input;
#endif
    bool revisable=false;
    std::wstring recovery;

    // Only a wake-up crosses the window-message boundary. Coalesce stale
    // hypotheses while the user has the tray menu open.
    std::mutex lock;
    std::pair<UINT, std::wstring> latest{};
    void send(UINT msg, std::wstring value = {}) {
        std::lock_guard<std::mutex> guard(lock);
        bool notify = !latest.first;
        latest = {msg, std::move(value)};
        if (notify) PostMessageW(hwnd, started, 0, 0);
    }
    std::pair<UINT, std::wstring> take() {
        std::lock_guard<std::mutex> guard(lock);
        return std::exchange(latest, {});
    }
    bool stopped() const { return quit || WaitForSingleObject(stop, 0) != WAIT_TIMEOUT; }
    void cut() noexcept {
#ifndef IMESOLO_WAV_TEST
        if (input) input->cut();
#endif
    }
    void run() {
        SessionCache cache;
        for (;;) {
            const auto pending=WaitForSingleObject(start,cache.timeout());
            if (quit || pending==WAIT_FAILED) break;
            if (pending==WAIT_TIMEOUT) {
                cache.release();
                continue;
            }
            if(pending != WAIT_OBJECT_0) break;
            try {
#ifdef IMESOLO_WAV_TEST
                ReplayMic mic;
                if (stopped()) { send(done); continue; }
                mic.start();
#else
                auto& mic = *input;
                if (!mic.start([this] { return stopped(); })) { send(done); continue; }
#endif
                if (cancel) { cut(); send(done); continue; }
                auto engine=cache.acquire();
                if (cancel) { cut(); send(done); continue; }
                engine->begin();
                if (!stopped()) send(started);
                std::wstring last;
                unsigned revision=engine->revision();
                ULONGLONG lastMeter=0;
                int peak=0,previous=-1;
                auto consume = [&](const void* pcm, unsigned bytes) {
                    if (cancel) return;
                    if (stopped()) {
                        // Only pre-stop PCM remains. It belongs in the final
                        // result, never in another listening meter or draft.
                        engine->feed(pcm, bytes);
                        return;
                    }
                    // Monitor a read-only subset; the full unmodified PCM goes to the engine.
                    auto samples=static_cast<const short*>(pcm);
                    for(unsigned i=0;i<bytes/2;i+=4){
                        int a=samples[i]; if(a<0)a=-a;
                        if(a>peak)peak=a;
                    }
                    auto now=GetTickCount64();
                    if(now-lastMeter>=78){
                        int value=0;
                        for(int t=50;t<peak && value<10;t*=2) ++value;
                        if(value!=previous)PostMessageW(hwnd,level,value,0);
                        previous=value; lastMeter=now; peak=0;
                    }
                    engine->feed(pcm,bytes);
                    if(engine->revision()==revision || stopped())return;
                    revision=engine->revision();
                    // Only verified edit ranges may receive text that can still change.
                    auto next=revisable ? engine->preview() : engine->stable();
                    if (next==last) return;
                    last=next;
                    send(draft,std::move(next));
                };
                HANDLE events[]{stop, mic.ready()};
                while (!cancel) {
                    auto result = WaitForMultipleObjects(2, events, FALSE, 4000);
                    if (result == WAIT_OBJECT_0) break;
                    if (result != WAIT_OBJECT_0 + 1) throw std::runtime_error("麦克风无响应，请检查输入设备");
                    mic.drain(consume);
                }
                mic.finish(consume);
                if (cancel) engine->cancel();
                send(done, cancel ? L"" : engine->finish());
            } catch (const std::exception& e) {
                cut();
                if(cache.model)recovery=cache.model->preview();
                cache.release();
                send(error, wide(e.what()));
            }
        }
    }
    void begin(HWND window,bool editable) {
        if (!start || !stop) throw std::runtime_error("无法创建录音事件");
        hwnd = window;
        recovery.clear();revisable=editable;
        if (!thread.joinable()) {
#ifndef IMESOLO_WAV_TEST
            input = std::make_unique<Microphone>();
#endif
            thread = std::thread([this] { run(); });
        }
        cancel = false;
        ResetEvent(stop);
        SetEvent(start);
    }
    void end(bool discard) {
        if (discard) cancel = true;
        SetEvent(stop);
        // Do not rely on run() returning from a model call to release WinMM.
        cut();
    }
    ~Worker() {
        if (thread.joinable()) {
            quit = true;
            end(true);
            SetEvent(start);
            thread.join();
        }
        if (start) CloseHandle(start);
        if (stop) CloseHandle(stop);
    }
};
