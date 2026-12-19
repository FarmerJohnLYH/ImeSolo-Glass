#pragma once
#include "runtime.hpp"
#include "segments.hpp"
#include "text.hpp"
#include "utf.hpp"
#include <cstring>

namespace esr {
// All SDK calls run on one thread. Model memory survives multiple hotkey cycles.
class Engine {
    static constexpr Resource ids[] = {{120, "MLP_YN"}, {118, "LM"}, {119, "MLP_VAD"}, {110, "WORD"}};
    static constexpr const char* files[] = {
        "esr/res/shurufa_ed_iter0_part8_online_fixpoint_res_8bit_word_embedding_8bit_addconv_14839_att_384.bin",
        "esr/res/chneng_srf_lm_7348_zqjin_20201231.bin",
        "esr/res/EVAD_MID_LSTM_NF_SRF_cat3_FBN40_qrwang2_ad8a_20190415_encrypt.bin",
        "esr/res/chneng_srf_word_a6ef_zqjin_20201231.bin"};
    static constexpr unsigned sizes[] = {43280484, 9539966, 1652328, 3450585};
    Manager* manager = nullptr;
    Session* session = nullptr;
    Uninit uninit = nullptr;
    int added = 0;
    bool active = false, first = true;
    std::wstring text, partial;
    Segments segment;
    unsigned version=0;

    static void check(int rc, const char* step) {
        if (rc) throw std::runtime_error(std::string(step) + "失败，错误码 " + std::to_string(rc));
    }
    void open() {
        const char* settings[][2] = {{"wesr_param_sid", "ImeSolo"},
                                     {"wdec_param_lm_score_factor", "0.5"},
                                     {"wvad_param_vad_threshold", "0.1332"},
                                     {"wvad_param_nEnergyThreshold", "9"},
                                     {"wvad_param_vad_responsetimeout", "6000"},
                                     {"wesr_param_bVadOn", "1"},
                                     {"wvad_param_nEndGap", "40"},
                                     {"wvad_param_vad_speechend", "600"},
                                     {"wesr_param_bVadLinkOn", "0"},
                                     {"wesr_param_character_encoding", "utf-8"}};
        for (auto& p : settings) check(session->set(p[0], p[1]), p[0]);
        check(session->start(ids, 4), "开始识别");
        active = true;
        first = true;
    }
    void stop() noexcept {
        if (active) session->stop();
        active = false;
    }
    void read() {
        const Result* r = nullptr;
        check(session->read(&r, "pgs,plain"), "读取识别结果");
        if (!r) return;
        for (int i = 0; i < r->count; ++i) {
            const auto& row = r->rows[i];
            if (!row.value || !row.format) continue;
            if (!strcmp(row.format, "plain")) {
                ++version;
                text += words(wide(row.value));
                partial.clear();
            } else if (!strcmp(row.format, "pgs")) {
                ++version;
                partial = wide(row.value);
                if (auto pos = partial.find(L'{'); pos != partial.npos) partial.resize(pos);
            }
        }
        if (r->status == 2) stop();
    }

  public:
    Engine() = default;
    Engine(const Engine&) = delete;
    Engine& operator=(const Engine&) = delete;
    ~Engine() {
        stop();
        if (session) manager->destroy(session);
        for (int i = 0; i < added; ++i) manager->remove(ids + i);
        if (manager) uninit(manager);
    }
    void load() {
        // These DLLs are pinned for the process lifetime. Do not acquire another
        // module reference every time an idle model is recreated.
        static const HMODULE dll = loadRuntime();
        Init init{};
        const auto startAddress = GetProcAddress(dll, "wEsrInitialize");
        const auto stopAddress = GetProcAddress(dll, "wEsrUninitialize");
        static_assert(sizeof(init) == sizeof(startAddress) && sizeof(uninit) == sizeof(stopAddress));
        std::memcpy(&init, &startAddress, sizeof init);
        std::memcpy(&uninit, &stopAddress, sizeof uninit);
        if (!init || !uninit) throw std::runtime_error("识别引擎版本不匹配");
        check(init(&manager, "esr", 0, "EdgeEsr1.17.12SSE"), "初始化引擎");
        if (!manager) throw std::runtime_error("引擎初始化异常");
        for (; added < 4; ++added) {
            WIN32_FILE_ATTRIBUTE_DATA info{};
            if (!GetFileAttributesExA(files[added], GetFileExInfoStandard, &info) || info.nFileSizeHigh ||
                info.nFileSizeLow != sizes[added])
                throw std::runtime_error("模型文件不完整，请重新解压");
            const auto from = (added == 0 || added == 2) ? "FromFile" : "FromFileNonLoad";
            check(manager->add(ids + added, files[added], from, 0, int(sizes[added]), nullptr, 0, 0),
                  "加载模型");
        }
        check(manager->create(&session), "创建识别器");
    }
    void begin() {
        cancel();
        open();
    }
    void cancel() noexcept {
        stop();
        segment={};
        text.clear();
        partial.clear();
    }
    void feed(const void* pcm, unsigned bytes) {
        if (!bytes) return;
        if (!active) open(); // The engine may finalize a sentence before the hotkey.
        check(session->write(pcm, int(bytes), first ? 0 : 1), "传入音频");
        first = false;
        read();
        if (segment.push(pcm,bytes)) {
            flush();
            partial.clear();
            ++version;
        }
    }
    unsigned revision() const { return version; }
    const std::wstring& stable() const { return text; }
    std::wstring preview() const { return text + partial; }
    void flush() {
        if (active && !first) {
            check(session->write(nullptr, 0, 2), "结束音频");
            const auto start = GetTickCount64();
            while (active) {
                read();
                if (!active) break;
                if (GetTickCount64() - start > 5000) throw std::runtime_error("等待识别结果超时");
                Sleep(5);
            }
        }
        stop();
    }
    std::wstring finish(){
        flush();
        return text;
    }
};
} // namespace esr
