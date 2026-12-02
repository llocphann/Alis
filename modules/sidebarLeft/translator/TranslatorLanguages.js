.pragma library

var DEFAULT_QUICK_CODES = ["en", "vi", "ja", "zh-CN", "ko", "fr", "de", "es"];

var LANGUAGES = [
    { code: "auto", name: "Auto-detect", nativeName: "Detect language" },
    { code: "af", name: "Afrikaans", nativeName: "Afrikaans" },
    { code: "am", name: "Amharic", nativeName: "አማርኛ" },
    { code: "ar", name: "Arabic", nativeName: "العربية" },
    { code: "az", name: "Azerbaijani", nativeName: "Azərbaycan" },
    { code: "be", name: "Belarusian", nativeName: "Беларуская" },
    { code: "bg", name: "Bulgarian", nativeName: "Български" },
    { code: "bn", name: "Bengali", nativeName: "বাংলা" },
    { code: "bs", name: "Bosnian", nativeName: "Bosanski" },
    { code: "ca", name: "Catalan", nativeName: "Català" },
    { code: "ceb", name: "Cebuano", nativeName: "Sinugbuanon" },
    { code: "co", name: "Corsican", nativeName: "Corsu" },
    { code: "cs", name: "Czech", nativeName: "Čeština" },
    { code: "cy", name: "Welsh", nativeName: "Cymraeg" },
    { code: "da", name: "Danish", nativeName: "Dansk" },
    { code: "de", name: "German", nativeName: "Deutsch" },
    { code: "el", name: "Greek", nativeName: "Ελληνικά" },
    { code: "en", name: "English", nativeName: "English" },
    { code: "eo", name: "Esperanto", nativeName: "Esperanto" },
    { code: "es", name: "Spanish", nativeName: "Español" },
    { code: "et", name: "Estonian", nativeName: "Eesti" },
    { code: "eu", name: "Basque", nativeName: "Euskara" },
    { code: "fa", name: "Persian", nativeName: "فارسی" },
    { code: "fi", name: "Finnish", nativeName: "Suomi" },
    { code: "fr", name: "French", nativeName: "Français" },
    { code: "fy", name: "Western Frisian", nativeName: "Frysk" },
    { code: "ga", name: "Irish", nativeName: "Gaeilge" },
    { code: "gd", name: "Scottish Gaelic", nativeName: "Gàidhlig" },
    { code: "gl", name: "Galician", nativeName: "Galego" },
    { code: "gu", name: "Gujarati", nativeName: "ગુજરાતી" },
    { code: "ha", name: "Hausa", nativeName: "Hausa" },
    { code: "haw", name: "Hawaiian", nativeName: "ʻŌlelo Hawaiʻi" },
    { code: "he", name: "Hebrew", nativeName: "עברית" },
    { code: "hi", name: "Hindi", nativeName: "हिन्दी" },
    { code: "hmn", name: "Hmong", nativeName: "Hmoob" },
    { code: "hr", name: "Croatian", nativeName: "Hrvatski" },
    { code: "ht", name: "Haitian Creole", nativeName: "Kreyòl ayisyen" },
    { code: "hu", name: "Hungarian", nativeName: "Magyar" },
    { code: "hy", name: "Armenian", nativeName: "Հայերեն" },
    { code: "id", name: "Indonesian", nativeName: "Bahasa Indonesia" },
    { code: "ig", name: "Igbo", nativeName: "Asụsụ Igbo" },
    { code: "is", name: "Icelandic", nativeName: "Íslenska" },
    { code: "it", name: "Italian", nativeName: "Italiano" },
    { code: "ja", name: "Japanese", nativeName: "日本語" },
    { code: "jv", name: "Javanese", nativeName: "Basa Jawa" },
    { code: "ka", name: "Georgian", nativeName: "ქართული" },
    { code: "kk", name: "Kazakh", nativeName: "Қазақ тілі" },
    { code: "km", name: "Khmer", nativeName: "ខ្មែរ" },
    { code: "kn", name: "Kannada", nativeName: "ಕನ್ನಡ" },
    { code: "ko", name: "Korean", nativeName: "한국어" },
    { code: "ku", name: "Kurdish", nativeName: "Kurdî" },
    { code: "ky", name: "Kyrgyz", nativeName: "Кыргызча" },
    { code: "la", name: "Latin", nativeName: "Latina" },
    { code: "lb", name: "Luxembourgish", nativeName: "Lëtzebuergesch" },
    { code: "lo", name: "Lao", nativeName: "ລາວ" },
    { code: "lt", name: "Lithuanian", nativeName: "Lietuvių" },
    { code: "lv", name: "Latvian", nativeName: "Latviešu" },
    { code: "mg", name: "Malagasy", nativeName: "Malagasy" },
    { code: "mi", name: "Māori", nativeName: "Te Reo Māori" },
    { code: "mk", name: "Macedonian", nativeName: "Македонски" },
    { code: "ml", name: "Malayalam", nativeName: "മലയാളം" },
    { code: "mn", name: "Mongolian", nativeName: "Монгол" },
    { code: "mr", name: "Marathi", nativeName: "मराठी" },
    { code: "ms", name: "Malay", nativeName: "Bahasa Melayu" },
    { code: "mt", name: "Maltese", nativeName: "Malti" },
    { code: "my", name: "Myanmar (Burmese)", nativeName: "မြန်မာ" },
    { code: "ne", name: "Nepali", nativeName: "नेपाली" },
    { code: "nl", name: "Dutch", nativeName: "Nederlands" },
    { code: "no", name: "Norwegian", nativeName: "Norsk" },
    { code: "ny", name: "Chichewa", nativeName: "Chicheŵa" },
    { code: "or", name: "Odia (Oriya)", nativeName: "ଓଡ଼ିଆ" },
    { code: "pa", name: "Punjabi", nativeName: "ਪੰਜਾਬੀ" },
    { code: "pl", name: "Polish", nativeName: "Polski" },
    { code: "ps", name: "Pashto", nativeName: "پښتو" },
    { code: "pt", name: "Portuguese", nativeName: "Português" },
    { code: "ro", name: "Romanian", nativeName: "Română" },
    { code: "ru", name: "Russian", nativeName: "Русский" },
    { code: "rw", name: "Kinyarwanda", nativeName: "Ikinyarwanda" },
    { code: "sd", name: "Sindhi", nativeName: "سنڌي" },
    { code: "si", name: "Sinhala", nativeName: "සිංහල" },
    { code: "sk", name: "Slovak", nativeName: "Slovenčina" },
    { code: "sl", name: "Slovenian", nativeName: "Slovenščina" },
    { code: "sm", name: "Samoan", nativeName: "Gagana Sāmoa" },
    { code: "sn", name: "Shona", nativeName: "ChiShona" },
    { code: "so", name: "Somali", nativeName: "Soomaali" },
    { code: "sq", name: "Albanian", nativeName: "Shqip" },
    { code: "sr", name: "Serbian", nativeName: "Српски" },
    { code: "st", name: "Sesotho", nativeName: "Sesotho" },
    { code: "su", name: "Sundanese", nativeName: "Basa Sunda" },
    { code: "sv", name: "Swedish", nativeName: "Svenska" },
    { code: "sw", name: "Swahili", nativeName: "Kiswahili" },
    { code: "ta", name: "Tamil", nativeName: "தமிழ்" },
    { code: "te", name: "Telugu", nativeName: "తెలుగు" },
    { code: "tg", name: "Tajik", nativeName: "Тоҷикӣ" },
    { code: "th", name: "Thai", nativeName: "ไทย" },
    { code: "tk", name: "Turkmen", nativeName: "Türkmençe" },
    { code: "tl", name: "Filipino (Tagalog)", nativeName: "Filipino" },
    { code: "tr", name: "Turkish", nativeName: "Türkçe" },
    { code: "tt", name: "Tatar", nativeName: "Татарча" },
    { code: "ug", name: "Uyghur", nativeName: "ئۇيغۇرچە" },
    { code: "uk", name: "Ukrainian", nativeName: "Українська" },
    { code: "ur", name: "Urdu", nativeName: "اردو" },
    { code: "uz", name: "Uzbek", nativeName: "Oʻzbekcha" },
    { code: "vi", name: "Vietnamese", nativeName: "Tiếng Việt" },
    { code: "xh", name: "Xhosa", nativeName: "isiXhosa" },
    { code: "yi", name: "Yiddish", nativeName: "ייִדיש" },
    { code: "yo", name: "Yoruba", nativeName: "Èdè Yorùbá" },
    { code: "zh-CN", name: "Chinese (Simplified)", nativeName: "简体中文" },
    { code: "zh-TW", name: "Chinese (Traditional)", nativeName: "繁體中文" },
    { code: "zu", name: "Zulu", nativeName: "isiZulu" }
];

var _BY_CODE = null;
var _ALIASES = {
    "zh": "zh-CN",
    "zh-hans": "zh-CN",
    "zh-cn": "zh-CN",
    "zh-hant": "zh-TW",
    "zh-tw": "zh-TW",
    "iw": "he",
    "jw": "jv",
    "fil": "tl"
};

function _ensureIndex() {
    if (_BY_CODE !== null)
        return _BY_CODE;
    var map = {};
    for (var i = 0; i < LANGUAGES.length; ++i) {
        var entry = LANGUAGES[i];
        map[entry.code.toLowerCase()] = entry;
    }
    _BY_CODE = map;
    return map;
}

function normalizeCode(rawCode) {
    var s = String(rawCode === undefined || rawCode === null ? "" : rawCode).trim();
    if (!s)
        return "";
    var lower = s.toLowerCase().replace(/_/g, "-");
    if (_ALIASES[lower])
        return _ALIASES[lower];
    var map = _ensureIndex();
    if (map[lower])
        return map[lower].code;
    return s;
}

function entryFor(rawCode) {
    var code = normalizeCode(rawCode);
    if (!code)
        return { code: "", name: "", nativeName: "" };
    var map = _ensureIndex();
    var found = map[code.toLowerCase()];
    if (found)
        return found;
    return { code: code, name: code.toUpperCase(), nativeName: code };
}

function labelFor(rawCode) {
    return entryFor(rawCode).name;
}

function nativeLabelFor(rawCode) {
    var e = entryFor(rawCode);
    return e.nativeName || e.name;
}

function shortBadgeFor(rawCode) {
    var code = normalizeCode(rawCode);
    if (!code || code === "auto")
        return "AUTO";
    return code.toUpperCase();
}

function normalizeSearch(text) {
    var s = String(text === undefined || text === null ? "" : text).trim().toLowerCase();
    if (!s)
        return "";
    if (typeof s.normalize === "function") {
        s = s.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }
    s = s.replace(/đ/g, "d");
    return s;
}

function _buildCandidateList(codes, includeAuto) {
    var source = (codes && codes.length > 0) ? codes : LANGUAGES.map(function (e) { return e.code; });
    var seen = {};
    var entries = [];
    if (includeAuto) {
        seen["auto"] = true;
        entries.push(entryFor("auto"));
    }
    for (var i = 0; i < source.length; ++i) {
        var norm = normalizeCode(source[i]);
        if (!norm)
            continue;
        var key = norm.toLowerCase();
        if (key === "auto")
            continue;
        if (seen[key])
            continue;
        seen[key] = true;
        entries.push(entryFor(norm));
    }
    // Keep any catalog languages present if caller only passed ["auto"] placeholder
    if (entries.length <= (includeAuto ? 1 : 0)) {
        for (var j = 0; j < LANGUAGES.length; ++j) {
            var cat = LANGUAGES[j];
            if (cat.code === "auto")
                continue;
            var cKey = cat.code.toLowerCase();
            if (!seen[cKey]) {
                seen[cKey] = true;
                entries.push(cat);
            }
        }
    }
    return entries;
}

function filterLanguages(codes, query, includeAuto) {
    var allowAuto = includeAuto === undefined ? true : Boolean(includeAuto);
    var all = _buildCandidateList(codes, allowAuto);
    var q = normalizeSearch(query);
    if (!q) {
        var autoHead = [];
        var rest = [];
        for (var i = 0; i < all.length; ++i) {
            if (all[i].code === "auto")
                autoHead.push(all[i]);
            else
                rest.push(all[i]);
        }
        rest.sort(function (a, b) {
            return a.name.localeCompare(b.name);
        });
        return autoHead.concat(rest);
    }
    var ranked = [];
    for (var k = 0; k < all.length; ++k) {
        var item = all[k];
        var nCode = normalizeSearch(item.code);
        var nName = normalizeSearch(item.name);
        var nNative = normalizeSearch(item.nativeName);
        var score = -1;
        if (nCode === q)
            score = 0;
        else if (nName === q || nNative === q)
            score = 1;
        else if (nName.indexOf(q) === 0 || nNative.indexOf(q) === 0)
            score = 2;
        else if (nCode.indexOf(q) === 0)
            score = 3;
        else if (nName.indexOf(q) >= 0 || nNative.indexOf(q) >= 0)
            score = 4;
        else if (nCode.indexOf(q) >= 0)
            score = 5;
        if (score >= 0)
            ranked.push({ score: score, entry: item });
    }
    ranked.sort(function (a, b) {
        if (a.score !== b.score)
            return a.score - b.score;
        return a.entry.name.localeCompare(b.entry.name);
    });
    return ranked.map(function (r) { return r.entry; });
}
