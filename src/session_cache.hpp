#pragma once
#include "engine.hpp"
#include <memory>

// Weight lifetime is independent from the taskbar lifetime.
// This object is confined to the recording worker.
struct SessionCache {
    std::unique_ptr<esr::Engine> model;
    DWORD timeout() const {return model?60000u:INFINITE;}
    esr::Engine* acquire() {
        if (!model) {
            auto next=std::make_unique<esr::Engine>();
            next->load();
            model=std::move(next);
        }
        return model.get();
    }
    void release(){model.reset();}
};
