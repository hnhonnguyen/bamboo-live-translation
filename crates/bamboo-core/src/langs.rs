//! Language registry: HY-MT2 languages, TinyASR packs and TTS backends.

use serde::Serialize;

#[derive(Clone, Copy, Debug, Serialize)]
pub struct Lang {
    /// HY-MT2 language code (also used as the app-wide language id).
    pub code: &'static str,
    /// English name — what Hy-MT2 prompts expect as `{target_lang}`.
    pub en: &'static str,
    /// Chinese name (kept for completeness / debugging).
    pub zh: &'static str,
    /// Native display name.
    pub native: &'static str,
    /// Language code to recognise speech with, or `None` if no TinyASR pack covers it.
    pub asr_pack: Option<&'static str>,
    /// Which TTS backend is used when this is the target language.
    pub tts: TtsBackend,
    /// macOS `say` locale prefixes to look for when TTS falls back to system voices.
    pub say_locales: &'static [&'static str],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub enum TtsBackend {
    /// VietTiny-TTS (Vietnamese + English, 24 voices, on-device ONNX).
    VietTiny,
    /// macOS `say` system voices.
    System,
}

use TtsBackend::*;

/// The 38 languages supported by Hy-MT2, in the order of the official model card.
pub const LANGS: &[Lang] = &[
    Lang { code: "vi", en: "Vietnamese", zh: "越南语", native: "Tiếng Việt", asr_pack: Some("vi"), tts: VietTiny, say_locales: &["vi_VN"] },
    Lang { code: "en", en: "English", zh: "英语", native: "English", asr_pack: Some("en-es-it-pt"), tts: VietTiny, say_locales: &["en_US", "en_GB", "en_AU"] },
    Lang { code: "zh", en: "Chinese", zh: "中文", native: "中文（简体）", asr_pack: Some("zh"), tts: System, say_locales: &["zh_CN"] },
    Lang { code: "zh-Hant", en: "Traditional Chinese", zh: "繁体中文", native: "中文（繁體）", asr_pack: Some("zh"), tts: System, say_locales: &["zh_TW", "zh_HK"] },
    Lang { code: "yue", en: "Cantonese", zh: "粤语", native: "粵語", asr_pack: Some("yue"), tts: System, say_locales: &["zh_HK", "yue_HK"] },
    Lang { code: "ja", en: "Japanese", zh: "日语", native: "日本語", asr_pack: Some("ja"), tts: System, say_locales: &["ja_JP"] },
    Lang { code: "ko", en: "Korean", zh: "韩语", native: "한국어", asr_pack: Some("ko"), tts: System, say_locales: &["ko_KR"] },
    Lang { code: "fr", en: "French", zh: "法语", native: "Français", asr_pack: Some("fr-de"), tts: System, say_locales: &["fr_FR", "fr_CA"] },
    Lang { code: "de", en: "German", zh: "德语", native: "Deutsch", asr_pack: Some("fr-de"), tts: System, say_locales: &["de_DE", "de_AT"] },
    Lang { code: "es", en: "Spanish", zh: "西班牙语", native: "Español", asr_pack: Some("en-es-it-pt"), tts: System, say_locales: &["es_ES", "es_MX", "es_US"] },
    Lang { code: "it", en: "Italian", zh: "意大利语", native: "Italiano", asr_pack: Some("en-es-it-pt"), tts: System, say_locales: &["it_IT"] },
    Lang { code: "pt", en: "Portuguese", zh: "葡萄牙语", native: "Português", asr_pack: Some("en-es-it-pt"), tts: System, say_locales: &["pt_BR", "pt_PT"] },
    Lang { code: "ru", en: "Russian", zh: "俄语", native: "Русский", asr_pack: Some("en-ru-uk"), tts: System, say_locales: &["ru_RU"] },
    Lang { code: "uk", en: "Ukrainian", zh: "乌克兰语", native: "Українська", asr_pack: Some("en-ru-uk"), tts: System, say_locales: &["uk_UA"] },
    Lang { code: "ar", en: "Arabic", zh: "阿拉伯语", native: "العربية", asr_pack: Some("ar"), tts: System, say_locales: &["ar_SA"] },
    Lang { code: "tr", en: "Turkish", zh: "土耳其语", native: "Türkçe", asr_pack: Some("tr-az"), tts: System, say_locales: &["tr_TR"] },
    Lang { code: "th", en: "Thai", zh: "泰语", native: "ไทย", asr_pack: Some("th-lo"), tts: System, say_locales: &["th_TH"] },
    Lang { code: "id", en: "Indonesian", zh: "印尼语", native: "Bahasa Indonesia", asr_pack: Some("id-ms"), tts: System, say_locales: &["id_ID"] },
    Lang { code: "ms", en: "Malay", zh: "马来语", native: "Bahasa Melayu", asr_pack: Some("id-ms"), tts: System, say_locales: &["ms_MY"] },
    Lang { code: "tl", en: "Filipino", zh: "菲律宾语", native: "Filipino", asr_pack: None, tts: System, say_locales: &["fil_PH", "en_PH"] },
    Lang { code: "hi", en: "Hindi", zh: "印地语", native: "हिन्दी", asr_pack: Some("hi-mr-ur"), tts: System, say_locales: &["hi_IN"] },
    Lang { code: "bn", en: "Bengali", zh: "孟加拉语", native: "বাংলা", asr_pack: Some("gu-bn-pa-si-or-as"), tts: System, say_locales: &["bn_IN", "bn_BD"] },
    Lang { code: "ta", en: "Tamil", zh: "泰米尔语", native: "தமிழ்", asr_pack: Some("ta-te-kn-ml"), tts: System, say_locales: &["ta_IN"] },
    Lang { code: "te", en: "Telugu", zh: "泰卢固语", native: "తెలుగు", asr_pack: Some("ta-te-kn-ml"), tts: System, say_locales: &["te_IN"] },
    Lang { code: "mr", en: "Marathi", zh: "马拉地语", native: "मराठी", asr_pack: Some("hi-mr-ur"), tts: System, say_locales: &["mr_IN"] },
    Lang { code: "gu", en: "Gujarati", zh: "古吉拉特语", native: "ગુજરાતી", asr_pack: Some("gu-bn-pa-si-or-as"), tts: System, say_locales: &["gu_IN"] },
    Lang { code: "ur", en: "Urdu", zh: "乌尔都语", native: "اردو", asr_pack: Some("hi-mr-ur"), tts: System, say_locales: &["ur_PK", "ur_IN"] },
    Lang { code: "fa", en: "Persian", zh: "波斯语", native: "فارسی", asr_pack: Some("fa"), tts: System, say_locales: &["fa_IR"] },
    Lang { code: "he", en: "Hebrew", zh: "希伯来语", native: "עברית", asr_pack: Some("he"), tts: System, say_locales: &["he_IL"] },
    Lang { code: "pl", en: "Polish", zh: "波兰语", native: "Polski", asr_pack: Some("pl-cs-sk"), tts: System, say_locales: &["pl_PL"] },
    Lang { code: "cs", en: "Czech", zh: "捷克语", native: "Čeština", asr_pack: Some("pl-cs-sk"), tts: System, say_locales: &["cs_CZ"] },
    Lang { code: "nl", en: "Dutch", zh: "荷兰语", native: "Nederlands", asr_pack: Some("nl-sv-no-da-is-af"), tts: System, say_locales: &["nl_NL", "nl_BE"] },
    Lang { code: "km", en: "Khmer", zh: "高棉语", native: "ភាសាខ្មែរ", asr_pack: Some("en-km"), tts: System, say_locales: &["km_KH"] },
    Lang { code: "my", en: "Burmese", zh: "缅甸语", native: "မြန်မာ", asr_pack: Some("my"), tts: System, say_locales: &["my_MM"] },
    Lang { code: "kk", en: "Kazakh", zh: "哈萨克语", native: "Қазақша", asr_pack: Some("kk-ky"), tts: System, say_locales: &["kk_KZ"] },
    Lang { code: "mn", en: "Mongolian", zh: "蒙古语", native: "Монгол", asr_pack: Some("mn"), tts: System, say_locales: &["mn_MN"] },
    Lang { code: "bo", en: "Tibetan", zh: "藏语", native: "བོད་སྐད", asr_pack: None, tts: System, say_locales: &["bo_CN", "bo_IN"] },
    Lang { code: "ug", en: "Uyghur", zh: "维吾尔语", native: "ئۇيغۇرچە", asr_pack: None, tts: System, say_locales: &["ug_CN"] },
];

pub fn lang(code: &str) -> Option<&'static Lang> {
    LANGS.iter().find(|l| l.code.eq_ignore_ascii_case(code))
}

/// TinyASR language packs as published on Hugging Face (`TelegramMessenger/TinyASR/models`).
#[derive(Clone, Copy, Debug, Serialize)]
pub struct AsrPack {
    pub id: &'static str,
    pub langs: &'static [&'static str],
    /// Approximate download size in MiB.
    pub size_mb: u32,
}

/// Every TinyASR pack, with the languages it recognises.
pub const ASR_PACKS: &[AsrPack] = &[
    AsrPack { id: "vi", langs: &["vi"], size_mb: 35 },
    AsrPack { id: "en-es-it-pt", langs: &["en", "es", "it", "pt"], size_mb: 31 },
    AsrPack { id: "en-ru-uk", langs: &["en", "ru", "uk"], size_mb: 32 },
    AsrPack { id: "en-fa", langs: &["en", "fa"], size_mb: 30 },
    AsrPack { id: "en-km", langs: &["en", "km"], size_mb: 30 },
    AsrPack { id: "zh", langs: &["zh", "zh-Hant"], size_mb: 36 },
    AsrPack { id: "yue", langs: &["yue"], size_mb: 38 },
    AsrPack { id: "ja", langs: &["ja"], size_mb: 37 },
    AsrPack { id: "ko", langs: &["ko"], size_mb: 36 },
    AsrPack { id: "fr-de", langs: &["fr", "de"], size_mb: 31 },
    AsrPack { id: "ar", langs: &["ar"], size_mb: 30 },
    AsrPack { id: "tr-az", langs: &["tr", "az"], size_mb: 31 },
    AsrPack { id: "th-lo", langs: &["th", "lo"], size_mb: 36 },
    AsrPack { id: "id-ms", langs: &["id", "ms"], size_mb: 31 },
    AsrPack { id: "hi-mr-ur", langs: &["hi", "mr", "ur"], size_mb: 30 },
    AsrPack { id: "gu-bn-pa-si-or-as", langs: &["gu", "bn", "pa", "si", "or", "as"], size_mb: 37 },
    AsrPack { id: "ta-te-kn-ml", langs: &["ta", "te", "kn", "ml"], size_mb: 37 },
    AsrPack { id: "pl-cs-sk", langs: &["pl", "cs", "sk"], size_mb: 35 },
    AsrPack { id: "nl-sv-no-da-is-af", langs: &["nl", "sv", "no", "da", "is", "af"], size_mb: 37 },
    AsrPack { id: "he", langs: &["he"], size_mb: 36 },
    AsrPack { id: "fa", langs: &["fa"], size_mb: 34 },
    AsrPack { id: "kk-ky", langs: &["kk", "ky"], size_mb: 36 },
    AsrPack { id: "mn", langs: &["mn"], size_mb: 35 },
    AsrPack { id: "my", langs: &["my"], size_mb: 35 },
    AsrPack { id: "bg-sr-hr-bs-sl-mk", langs: &["bg", "sr", "hr", "bs", "sl", "mk"], size_mb: 35 },
    AsrPack { id: "el", langs: &["el"], size_mb: 35 },
    AsrPack { id: "hu-fi-et", langs: &["hu", "fi", "et"], size_mb: 36 },
    AsrPack { id: "lt-lv", langs: &["lt", "lv"], size_mb: 35 },
    AsrPack { id: "ro-sq", langs: &["ro", "sq"], size_mb: 35 },
    AsrPack { id: "am", langs: &["am"], size_mb: 35 },
    AsrPack { id: "be", langs: &["be"], size_mb: 36 },
    AsrPack { id: "bn", langs: &["bn"], size_mb: 34 },
    AsrPack { id: "ka-hy", langs: &["ka", "hy"], size_mb: 35 },
    AsrPack { id: "ku", langs: &["ku"], size_mb: 35 },
    AsrPack { id: "tg", langs: &["tg"], size_mb: 35 },
    AsrPack { id: "tk", langs: &["tk"], size_mb: 35 },
    AsrPack { id: "tt-ba", langs: &["tt", "ba"], size_mb: 36 },
    AsrPack { id: "uz", langs: &["uz"], size_mb: 35 },
];

pub fn asr_pack(id: &str) -> Option<&'static AsrPack> {
    ASR_PACKS.iter().find(|p| p.id == id)
}

/// Packs that can recognise `lang_code` (falls back to the base language for variants like `zh-Hant`).
pub fn packs_for(lang_code: &str) -> Vec<&'static AsrPack> {
    let code = lang(lang_code).map(|l| l.code).unwrap_or(lang_code);
    let base = code.split('-').next().unwrap_or(code);
    let mut v: Vec<&'static AsrPack> = ASR_PACKS.iter().filter(|p| p.langs.contains(&code)).collect();
    if v.is_empty() {
        v = ASR_PACKS.iter().filter(|p| p.langs.contains(&base)).collect();
    }
    v
}

/// Default voices of VietTiny-TTS.
#[derive(Clone, Copy, Debug, Serialize)]
pub struct VietVoice {
    pub id: &'static str,
    pub name: &'static str,
    pub gender: &'static str,
    pub region: &'static str,
    /// Works well for English text too (Vietnamese voices are bilingual; keep all).
    pub flag: &'static str,
}

pub const VIETVOICES: &[VietVoice] = &[
    VietVoice { id: "truc_ly", name: "Trúc Ly", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "ngoc_huyen", name: "Ngọc Huyền", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "hai_dang", name: "Hải Đăng", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "adam_bua", name: "Adam bựa", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "thien_minh", name: "Thiện Minh", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "mai_anh", name: "Mai Anh", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "thien_tam_duc", name: "Thiền Tâm Đức", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "minh_duc", name: "Minh Đức", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "pham_tuyen", name: "Phạm Tuyên", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "xuan_vinh", name: "Xuân Vĩnh", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "thanh_binh", name: "Thanh Bình", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "ngoc_linh", name: "Ngọc Linh", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "doan_trang", name: "Đoan Trang", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "quynh_anh", name: "Quỳnh Anh", gender: "Nữ", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "quoc_tuan", name: "Quốc Tuấn", gender: "Nam", region: "Bắc", flag: "🇻🇳" },
    VietVoice { id: "quang_son", name: "Quang Sơn", gender: "Nam", region: "Trung", flag: "🇻🇳" },
    VietVoice { id: "ngoc_tran", name: "Ngọc Trân", gender: "Nữ", region: "Trung", flag: "🇻🇳" },
    VietVoice { id: "thai_son", name: "Thái Sơn", gender: "Nam", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "thuc_doan", name: "Thục Đoan", gender: "Nữ", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "thuy_dung", name: "Thùy Dung", gender: "Nữ", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "minh_triet", name: "Minh Triết", gender: "Nam", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "my_duyen", name: "Mỹ Duyên", gender: "Nữ", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "duc_tri", name: "Đức Trí", gender: "Nam", region: "Nam", flag: "🇻🇳" },
    VietVoice { id: "kim_thanh", name: "Kim Thanh", gender: "Nữ", region: "Nam", flag: "🇻🇳" },
];

pub fn viet_voice(id: &str) -> Option<&'static VietVoice> {
    VIETVOICES.iter().find(|v| v.id == id)
}

/// Pick a distinct VietTiny voice for a speaker (0-based): speaker 0 keeps the user's chosen voice,
/// later speakers alternate gender and never reuse a voice. Skips the novelty "adam_bua" voice unless
/// it is the user's base voice.
pub fn speaker_voice(base: &str, speaker_index: usize) -> &'static str {
    let base_voice = viet_voice(base).or_else(|| viet_voice("hai_dang")).unwrap_or(&VIETVOICES[0]);
    if speaker_index == 0 {
        return base_voice.id;
    }
    let mut ordered: Vec<&'static VietVoice> = vec![base_voice];
    while ordered.len() < VIETVOICES.len() {
        let prev_gender = ordered.last().map(|v| v.gender).unwrap_or("Nam");
        let want_opposite = ordered.len() % 2 == 1;
        let target_gender = if want_opposite {
            if prev_gender == "Nữ" { "Nam" } else { "Nữ" }
        } else {
            base_voice.gender
        };
        let pick = VIETVOICES
            .iter()
            .find(|v| {
                !ordered.iter().any(|o| o.id == v.id)
                    && v.gender == target_gender
                    && (v.id != "adam_bua" || base_voice.id == "adam_bua")
            })
            .or_else(|| {
                VIETVOICES
                    .iter()
                    .find(|v| !ordered.iter().any(|o| o.id == v.id) && (v.id != "adam_bua" || base_voice.id == "adam_bua"))
            })
            .or_else(|| VIETVOICES.iter().find(|v| !ordered.iter().any(|o| o.id == v.id)));
        let Some(v) = pick else { break };
        ordered.push(v);
    }
    ordered.get(speaker_index).map(|v| v.id).unwrap_or(base_voice.id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn registry_is_consistent() {
        assert_eq!(LANGS.len(), 38);
        for l in LANGS {
            if let Some(pack) = l.asr_pack {
                let p = asr_pack(pack).unwrap_or_else(|| panic!("missing pack {pack} for {}", l.code));
                assert!(p.langs.contains(&l.code), "pack {} does not list {}", p.id, l.code);
            }
        }
        assert_eq!(VIETVOICES.len(), 24);
        assert_eq!(packs_for("zh-Hant")[0].id, "zh");
    }

    #[test]
    fn speaker_voices_are_distinct_and_alternate_gender() {
        let base = "hai_dang";
        let v0 = speaker_voice(base, 0);
        let v1 = speaker_voice(base, 1);
        let v2 = speaker_voice(base, 2);
        assert_eq!(v0, base);
        assert_ne!(v0, v1);
        assert_ne!(v1, v2);
        assert_eq!(viet_voice(v1).unwrap().gender, "Nữ");
        assert_eq!(viet_voice(v2).unwrap().gender, "Nam");
        let mut seen = std::collections::HashSet::new();
        for i in 0..VIETVOICES.len() {
            let id = speaker_voice("truc_ly", i);
            assert!(seen.insert(id), "voice {id} reused for speaker {i}");
        }
        // Unknown/base fallback stays valid.
        assert_eq!(speaker_voice("does-not-exist", 0), "hai_dang");
        assert_eq!(speaker_voice(base, 99), base);
    }
}
