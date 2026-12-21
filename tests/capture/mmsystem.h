#pragma once
#include <deque>
using MMRESULT = unsigned;
using HWAVEIN = void*;
constexpr unsigned WAVE_FORMAT_PCM = 1, WAVE_MAPPER = 1000, CALLBACK_EVENT = 2, WHDR_DONE = 1,
                   MMSYSERR_NOERROR = 0;
struct WAVEFORMATEX {
    int codec, channels, sr, br, align, bits, extra;
};
struct WAVEHDR {
    char* lpData;
    unsigned dwBufferLength, dwBytesRecorded, dwFlags;
};
int openCount = 0, preparedCount = 0;
int failat = -1;
bool active = false;
HANDLE captureEvent = nullptr;
std::deque<WAVEHDR*> q;
int callno = 0;
bool fail() {
    return ++callno == failat;
}
MMRESULT waveInOpen(HWAVEIN* p, unsigned id, WAVEFORMATEX* f, DWORD_PTR ev, int zero, unsigned cb) {
    assert(id == WAVE_MAPPER && ev && zero == 0 &&
           cb == CALLBACK_EVENT);
    assert(f->sr == 16000 && f->align == 2 && f->br == 32000 && f->bits == 16 && f->channels == 1 &&
           f->codec == 1);
    if (fail()) return 1;
    captureEvent = reinterpret_cast<HANDLE>(ev);
    ++openCount;
    *p = &openCount;
    return 0;
}
MMRESULT waveInPrepareHeader(HWAVEIN d, WAVEHDR* h, unsigned sz) {
    assert(d == &openCount && h->dwBufferLength == 1280 && sz == sizeof(WAVEHDR));
    if (fail()) return 2;
    ++preparedCount;
    h->dwFlags = 2;
    return 0;
}
MMRESULT waveInAddBuffer(HWAVEIN d, WAVEHDR* h, unsigned sz) {
    assert(d == &openCount && (h->dwFlags & 2) && h->dwBytesRecorded == 0 && sz == sizeof(WAVEHDR));
    if (fail()) return 3;
    h->dwFlags = 2;
    q.push_back(h);
    return 0;
}
MMRESULT waveInStart(HWAVEIN d) {
    assert(d == &openCount && q.size() == 200);
    if (fail()) return 4;
    active = true;
    return 0;
}
void feed(unsigned index, unsigned len = 1280) {
    assert(active && !q.empty());
    auto h = q.front();
    q.pop_front();
    h->dwFlags |= WHDR_DONE;
    h->dwBytesRecorded = len;
    h->lpData[0] = static_cast<char>(index);
    SetEvent(captureEvent);
}
MMRESULT waveInStop(HWAVEIN d) {
    assert(d == &openCount && active);
    if (fail()) return 5;
    if (!q.empty()) feed(100, 142);
    active = false;
    return 0;
}
MMRESULT waveInReset(HWAVEIN d) {
    assert(d == &openCount);
    while (!q.empty()) {
        auto h = q.front();
        q.pop_front();
        h->dwFlags |= WHDR_DONE;
    }
    active = false;
    return 0;
}
MMRESULT waveInUnprepareHeader(HWAVEIN d, WAVEHDR* h, unsigned sz) {
    assert(d == &openCount && (h->dwFlags & 2) && sz == sizeof(WAVEHDR));
    --preparedCount;
    h->dwFlags = 0;
    return 0;
}
MMRESULT waveInClose(HWAVEIN d) {
    assert(d == &openCount && !active && preparedCount == 0 && q.empty());
    captureEvent = nullptr;
    --openCount;
    return 0;
}
