.pragma library
// Periodic Table of Elements — Complete 118-element dataset with IUPAC categories
// and ground-state electron configurations.

const categoryOrder = [
    'alkali',
    'alkalineEarth',
    'transition',
    'postTransition',
    'metalloid',
    'nonmetal',
    'nobleGas',
    'lanthanide',
    'actinide',
];

const niceTypes = {
    alkali: 'Alkali Metal',
    alkalineEarth: 'Alkaline Earth',
    transition: 'Transition Metal',
    postTransition: 'Post-Transition',
    metalloid: 'Metalloid',
    nonmetal: 'Reactive Nonmetal',
    nobleGas: 'Noble Gas',
    lanthanide: 'Lanthanide',
    actinide: 'Actinide',
    // Legacy aliases kept for backwards compatibility
    metal: 'Transition Metal',
    noblegas: 'Noble Gas',
    lanthanum: 'Lanthanide',
    actinium: 'Actinide',
};

// Harmonious base hue degrees (0..360) for each IUPAC group.
// QML blends these gently toward the active theme accent and steps lightness
// over Appearance.colors.colLayer1Base so both Dark and Light modes stay calm
// and guarantee >= 5.0 WCAG text contrast.
const categoryHueDegrees = {
    alkali: 8,
    alkalineEarth: 34,
    transition: 212,
    postTransition: 174,
    metalloid: 146,
    nonmetal: 98,
    nobleGas: 266,
    lanthanide: 312,
    actinide: 344,
    // Legacy aliases
    metal: 212,
    noblegas: 266,
    lanthanum: 312,
    actinium: 344,
};

function normalizeCategory(type) {
    if (!type) return 'empty';
    switch (type) {
        case 'metal': return 'transition';
        case 'noblegas': return 'nobleGas';
        case 'lanthanum': return 'lanthanide';
        case 'actinium': return 'actinide';
        default: return type;
    }
}

const electronConfigs = {
    1: '1s¹',
    2: '1s²',
    3: '[He] 2s¹',
    4: '[He] 2s²',
    5: '[He] 2s² 2p¹',
    6: '[He] 2s² 2p²',
    7: '[He] 2s² 2p³',
    8: '[He] 2s² 2p⁴',
    9: '[He] 2s² 2p⁵',
    10: '[He] 2s² 2p⁶',
    11: '[Ne] 3s¹',
    12: '[Ne] 3s²',
    13: '[Ne] 3s² 3p¹',
    14: '[Ne] 3s² 3p²',
    15: '[Ne] 3s² 3p³',
    16: '[Ne] 3s² 3p⁴',
    17: '[Ne] 3s² 3p⁵',
    18: '[Ne] 3s² 3p⁶',
    19: '[Ar] 4s¹',
    20: '[Ar] 4s²',
    21: '[Ar] 3d¹ 4s²',
    22: '[Ar] 3d² 4s²',
    23: '[Ar] 3d³ 4s²',
    24: '[Ar] 3d⁵ 4s¹',
    25: '[Ar] 3d⁵ 4s²',
    26: '[Ar] 3d⁶ 4s²',
    27: '[Ar] 3d⁷ 4s²',
    28: '[Ar] 3d⁸ 4s²',
    29: '[Ar] 3d¹⁰ 4s¹',
    30: '[Ar] 3d¹⁰ 4s²',
    31: '[Ar] 3d¹⁰ 4s² 4p¹',
    32: '[Ar] 3d¹⁰ 4s² 4p²',
    33: '[Ar] 3d¹⁰ 4s² 4p³',
    34: '[Ar] 3d¹⁰ 4s² 4p⁴',
    35: '[Ar] 3d¹⁰ 4s² 4p⁵',
    36: '[Ar] 3d¹⁰ 4s² 4p⁶',
    37: '[Kr] 5s¹',
    38: '[Kr] 5s²',
    39: '[Kr] 4d¹ 5s²',
    40: '[Kr] 4d² 5s²',
    41: '[Kr] 4d⁴ 5s¹',
    42: '[Kr] 4d⁵ 5s¹',
    43: '[Kr] 4d⁵ 5s²',
    44: '[Kr] 4d⁷ 5s¹',
    45: '[Kr] 4d⁸ 5s¹',
    46: '[Kr] 4d¹⁰',
    47: '[Kr] 4d¹⁰ 5s¹',
    48: '[Kr] 4d¹⁰ 5s²',
    49: '[Kr] 4d¹⁰ 5s² 5p¹',
    50: '[Kr] 4d¹⁰ 5s² 5p²',
    51: '[Kr] 4d¹⁰ 5s² 5p³',
    52: '[Kr] 4d¹⁰ 5s² 5p⁴',
    53: '[Kr] 4d¹⁰ 5s² 5p⁵',
    54: '[Kr] 4d¹⁰ 5s² 5p⁶',
    55: '[Xe] 6s¹',
    56: '[Xe] 6s²',
    57: '[Xe] 5d¹ 6s²',
    58: '[Xe] 4f¹ 5d¹ 6s²',
    59: '[Xe] 4f³ 6s²',
    60: '[Xe] 4f⁴ 6s²',
    61: '[Xe] 4f⁵ 6s²',
    62: '[Xe] 4f⁶ 6s²',
    63: '[Xe] 4f⁷ 6s²',
    64: '[Xe] 4f⁷ 5d¹ 6s²',
    65: '[Xe] 4f⁹ 6s²',
    66: '[Xe] 4f¹⁰ 6s²',
    67: '[Xe] 4f¹¹ 6s²',
    68: '[Xe] 4f¹² 6s²',
    69: '[Xe] 4f¹³ 6s²',
    70: '[Xe] 4f¹⁴ 6s²',
    71: '[Xe] 4f¹⁴ 5d¹ 6s²',
    72: '[Xe] 4f¹⁴ 5d² 6s²',
    73: '[Xe] 4f¹⁴ 5d³ 6s²',
    74: '[Xe] 4f¹⁴ 5d⁴ 6s²',
    75: '[Xe] 4f¹⁴ 5d⁵ 6s²',
    76: '[Xe] 4f¹⁴ 5d⁶ 6s²',
    77: '[Xe] 4f¹⁴ 5d⁷ 6s²',
    78: '[Xe] 4f¹⁴ 5d⁹ 6s¹',
    79: '[Xe] 4f¹⁴ 5d¹⁰ 6s¹',
    80: '[Xe] 4f¹⁴ 5d¹⁰ 6s²',
    81: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p¹',
    82: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p²',
    83: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p³',
    84: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p⁴',
    85: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p⁵',
    86: '[Xe] 4f¹⁴ 5d¹⁰ 6s² 6p⁶',
    87: '[Rn] 7s¹',
    88: '[Rn] 7s²',
    89: '[Rn] 6d¹ 7s²',
    90: '[Rn] 6d² 7s²',
    91: '[Rn] 5f² 6d¹ 7s²',
    92: '[Rn] 5f³ 6d¹ 7s²',
    93: '[Rn] 5f⁴ 6d¹ 7s²',
    94: '[Rn] 5f⁶ 7s²',
    95: '[Rn] 5f⁷ 7s²',
    96: '[Rn] 5f⁷ 6d¹ 7s²',
    97: '[Rn] 5f⁹ 7s²',
    98: '[Rn] 5f¹⁰ 7s²',
    99: '[Rn] 5f¹¹ 7s²',
    100: '[Rn] 5f¹² 7s²',
    101: '[Rn] 5f¹³ 7s²',
    102: '[Rn] 5f¹⁴ 7s²',
    103: '[Rn] 5f¹⁴ 7s² 7p¹',
    104: '[Rn] 5f¹⁴ 6d² 7s²',
    105: '[Rn] 5f¹⁴ 6d³ 7s²',
    106: '[Rn] 5f¹⁴ 6d⁴ 7s²',
    107: '[Rn] 5f¹⁴ 6d⁵ 7s²',
    108: '[Rn] 5f¹⁴ 6d⁶ 7s²',
    109: '[Rn] 5f¹⁴ 6d⁷ 7s²',
    110: '[Rn] 5f¹⁴ 6d⁸ 7s²',
    111: '[Rn] 5f¹⁴ 6d⁹ 7s²',
    112: '[Rn] 5f¹⁴ 6d¹⁰ 7s²',
    113: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p¹',
    114: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p²',
    115: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p³',
    116: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p⁴',
    117: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p⁵',
    118: '[Rn] 5f¹⁴ 6d¹⁰ 7s² 7p⁶',
};

function getElectronConfig(number) {
    return electronConfigs[number] || '';
}

function _empty() {
    return { name: '', symbol: '', number: -1, weight: 0, type: 'empty', config: '' };
}

function _el(name, symbol, number, weight, type) {
    return {
        name: name,
        symbol: symbol,
        number: number,
        weight: weight,
        type: type,
        config: electronConfigs[number] || '',
    };
}

// Main 7 periods (18 columns each)
const elements = [
    [
        _el('Hydrogen', 'H', 1, 1.008, 'nonmetal'),
        _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(),
        _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(),
        _el('Helium', 'He', 2, 4.003, 'nobleGas'),
    ],
    [
        _el('Lithium', 'Li', 3, 6.94, 'alkali'),
        _el('Beryllium', 'Be', 4, 9.012, 'alkalineEarth'),
        _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(),
        _el('Boron', 'B', 5, 10.81, 'metalloid'),
        _el('Carbon', 'C', 6, 12.011, 'nonmetal'),
        _el('Nitrogen', 'N', 7, 14.007, 'nonmetal'),
        _el('Oxygen', 'O', 8, 15.999, 'nonmetal'),
        _el('Fluorine', 'F', 9, 18.998, 'nonmetal'),
        _el('Neon', 'Ne', 10, 20.18, 'nobleGas'),
    ],
    [
        _el('Sodium', 'Na', 11, 22.99, 'alkali'),
        _el('Magnesium', 'Mg', 12, 24.305, 'alkalineEarth'),
        _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(), _empty(),
        _el('Aluminum', 'Al', 13, 26.982, 'postTransition'),
        _el('Silicon', 'Si', 14, 28.085, 'metalloid'),
        _el('Phosphorus', 'P', 15, 30.974, 'nonmetal'),
        _el('Sulfur', 'S', 16, 32.06, 'nonmetal'),
        _el('Chlorine', 'Cl', 17, 35.45, 'nonmetal'),
        _el('Argon', 'Ar', 18, 39.948, 'nobleGas'),
    ],
    [
        _el('Potassium', 'K', 19, 39.098, 'alkali'),
        _el('Calcium', 'Ca', 20, 40.078, 'alkalineEarth'),
        _el('Scandium', 'Sc', 21, 44.956, 'transition'),
        _el('Titanium', 'Ti', 22, 47.867, 'transition'),
        _el('Vanadium', 'V', 23, 50.942, 'transition'),
        _el('Chromium', 'Cr', 24, 51.996, 'transition'),
        _el('Manganese', 'Mn', 25, 54.938, 'transition'),
        _el('Iron', 'Fe', 26, 55.845, 'transition'),
        _el('Cobalt', 'Co', 27, 58.933, 'transition'),
        _el('Nickel', 'Ni', 28, 58.693, 'transition'),
        _el('Copper', 'Cu', 29, 63.546, 'transition'),
        _el('Zinc', 'Zn', 30, 65.38, 'transition'),
        _el('Gallium', 'Ga', 31, 69.723, 'postTransition'),
        _el('Germanium', 'Ge', 32, 72.63, 'metalloid'),
        _el('Arsenic', 'As', 33, 74.922, 'metalloid'),
        _el('Selenium', 'Se', 34, 78.971, 'nonmetal'),
        _el('Bromine', 'Br', 35, 79.904, 'nonmetal'),
        _el('Krypton', 'Kr', 36, 83.798, 'nobleGas'),
    ],
    [
        _el('Rubidium', 'Rb', 37, 85.468, 'alkali'),
        _el('Strontium', 'Sr', 38, 87.62, 'alkalineEarth'),
        _el('Yttrium', 'Y', 39, 88.906, 'transition'),
        _el('Zirconium', 'Zr', 40, 91.224, 'transition'),
        _el('Niobium', 'Nb', 41, 92.906, 'transition'),
        _el('Molybdenum', 'Mo', 42, 95.95, 'transition'),
        _el('Technetium', 'Tc', 43, 98, 'transition'),
        _el('Ruthenium', 'Ru', 44, 101.07, 'transition'),
        _el('Rhodium', 'Rh', 45, 102.91, 'transition'),
        _el('Palladium', 'Pd', 46, 106.42, 'transition'),
        _el('Silver', 'Ag', 47, 107.87, 'transition'),
        _el('Cadmium', 'Cd', 48, 112.41, 'transition'),
        _el('Indium', 'In', 49, 114.82, 'postTransition'),
        _el('Tin', 'Sn', 50, 118.71, 'postTransition'),
        _el('Antimony', 'Sb', 51, 121.76, 'metalloid'),
        _el('Tellurium', 'Te', 52, 127.6, 'metalloid'),
        _el('Iodine', 'I', 53, 126.9, 'nonmetal'),
        _el('Xenon', 'Xe', 54, 131.29, 'nobleGas'),
    ],
    [
        _el('Cesium', 'Cs', 55, 132.91, 'alkali'),
        _el('Barium', 'Ba', 56, 137.33, 'alkalineEarth'),
        _el('Lanthanum', 'La', 57, 138.91, 'lanthanide'),
        _el('Hafnium', 'Hf', 72, 178.49, 'transition'),
        _el('Tantalum', 'Ta', 73, 180.95, 'transition'),
        _el('Tungsten', 'W', 74, 183.84, 'transition'),
        _el('Rhenium', 'Re', 75, 186.21, 'transition'),
        _el('Osmium', 'Os', 76, 190.23, 'transition'),
        _el('Iridium', 'Ir', 77, 192.22, 'transition'),
        _el('Platinum', 'Pt', 78, 195.08, 'transition'),
        _el('Gold', 'Au', 79, 196.97, 'transition'),
        _el('Mercury', 'Hg', 80, 200.59, 'transition'),
        _el('Thallium', 'Tl', 81, 204.38, 'postTransition'),
        _el('Lead', 'Pb', 82, 207.2, 'postTransition'),
        _el('Bismuth', 'Bi', 83, 208.98, 'postTransition'),
        _el('Polonium', 'Po', 84, 209, 'postTransition'),
        _el('Astatine', 'At', 85, 210, 'nonmetal'),
        _el('Radon', 'Rn', 86, 222, 'nobleGas'),
    ],
    [
        _el('Francium', 'Fr', 87, 223, 'alkali'),
        _el('Radium', 'Ra', 88, 226, 'alkalineEarth'),
        _el('Actinium', 'Ac', 89, 227, 'actinide'),
        _el('Rutherfordium', 'Rf', 104, 267, 'transition'),
        _el('Dubnium', 'Db', 105, 268, 'transition'),
        _el('Seaborgium', 'Sg', 106, 271, 'transition'),
        _el('Bohrium', 'Bh', 107, 272, 'transition'),
        _el('Hassium', 'Hs', 108, 277, 'transition'),
        _el('Meitnerium', 'Mt', 109, 278, 'transition'),
        _el('Darmstadtium', 'Ds', 110, 281, 'transition'),
        _el('Roentgenium', 'Rg', 111, 282, 'transition'),
        _el('Copernicium', 'Cn', 112, 285, 'transition'),
        _el('Nihonium', 'Nh', 113, 286, 'postTransition'),
        _el('Flerovium', 'Fl', 114, 289, 'postTransition'),
        _el('Moscovium', 'Mc', 115, 290, 'postTransition'),
        _el('Livermorium', 'Lv', 116, 293, 'postTransition'),
        _el('Tennessine', 'Ts', 117, 294, 'nonmetal'),
        _el('Oganesson', 'Og', 118, 294, 'nobleGas'),
    ],
];

// Lanthanides (58-71) and Actinides (90-103)
const series = [
    [
        _empty(), _empty(), _empty(),
        _el('Cerium', 'Ce', 58, 140.12, 'lanthanide'),
        _el('Praseodymium', 'Pr', 59, 140.91, 'lanthanide'),
        _el('Neodymium', 'Nd', 60, 144.24, 'lanthanide'),
        _el('Promethium', 'Pm', 61, 145, 'lanthanide'),
        _el('Samarium', 'Sm', 62, 150.36, 'lanthanide'),
        _el('Europium', 'Eu', 63, 151.96, 'lanthanide'),
        _el('Gadolinium', 'Gd', 64, 157.25, 'lanthanide'),
        _el('Terbium', 'Tb', 65, 158.93, 'lanthanide'),
        _el('Dysprosium', 'Dy', 66, 162.5, 'lanthanide'),
        _el('Holmium', 'Ho', 67, 164.93, 'lanthanide'),
        _el('Erbium', 'Er', 68, 167.26, 'lanthanide'),
        _el('Thulium', 'Tm', 69, 168.93, 'lanthanide'),
        _el('Ytterbium', 'Yb', 70, 173.04, 'lanthanide'),
        _el('Lutetium', 'Lu', 71, 174.97, 'lanthanide'),
        _empty(),
    ],
    [
        _empty(), _empty(), _empty(),
        _el('Thorium', 'Th', 90, 232.04, 'actinide'),
        _el('Protactinium', 'Pa', 91, 231.04, 'actinide'),
        _el('Uranium', 'U', 92, 238.03, 'actinide'),
        _el('Neptunium', 'Np', 93, 237, 'actinide'),
        _el('Plutonium', 'Pu', 94, 244, 'actinide'),
        _el('Americium', 'Am', 95, 243, 'actinide'),
        _el('Curium', 'Cm', 96, 247, 'actinide'),
        _el('Berkelium', 'Bk', 97, 247, 'actinide'),
        _el('Californium', 'Cf', 98, 251, 'actinide'),
        _el('Einsteinium', 'Es', 99, 252, 'actinide'),
        _el('Fermium', 'Fm', 100, 257, 'actinide'),
        _el('Mendelevium', 'Md', 101, 258, 'actinide'),
        _el('Nobelium', 'No', 102, 259, 'actinide'),
        _el('Lawrencium', 'Lr', 103, 266, 'actinide'),
        _empty(),
    ],
];

// Flat list of all 118 real elements in atomic-number order
const allElements = (function() {
    var list = [];
    for (var r = 0; r < elements.length; r++) {
        for (var c = 0; c < elements[r].length; c++) {
            if (elements[r][c].type !== 'empty') list.push(elements[r][c]);
        }
    }
    for (var sr = 0; sr < series.length; sr++) {
        for (var sc = 0; sc < series[sr].length; sc++) {
            if (series[sr][sc].type !== 'empty') list.push(series[sr][sc]);
        }
    }
    list.sort(function(a, b) { return a.number - b.number; });
    return list;
})();

function elementMatches(element, query, activeCategory) {
    if (!element || element.type === 'empty') return false;
    var cat = normalizeCategory(element.type);
    if (activeCategory && activeCategory !== 'all' && cat !== activeCategory)
        return false;
    var q = String(query || '').trim().toLowerCase();
    if (!q) return true;
    var catLabel = (niceTypes[cat] || cat).toLowerCase();
    return element.symbol.toLowerCase().indexOf(q) >= 0
        || element.name.toLowerCase().indexOf(q) >= 0
        || String(element.number) === q
        || String(element.number).indexOf(q) === 0
        || cat.toLowerCase().indexOf(q) >= 0
        || catLabel.indexOf(q) >= 0;
}

function categoryTheme(type, baseColor, accentColor, colorUtils) {
    var cat = normalizeCategory(type);
    var base = Qt.color(baseColor);
    var accent = Qt.color(accentColor);
    var isDark = base.hslLightness < 0.52;
    var baseDeg = categoryHueDegrees[cat] !== undefined ? categoryHueDegrees[cat] : 212;
    var pull = 0;
    if (accent.valid && accent.hslSaturation > 0.08) {
        var accentDeg = accent.hslHue * 360.0;
        var delta = ((accentDeg - baseDeg + 540.0) % 360.0) - 180.0;
        pull = Math.max(-12.0, Math.min(12.0, delta * 0.16));
    }
    var hue = (((baseDeg + pull) % 360.0) + 360.0) % 360.0 / 360.0;
    var swatchSeed = Qt.hsla(hue, isDark ? 0.64 : 0.66, isDark ? 0.70 : 0.42, 1.0);
    var swatch = colorUtils.ensureReadable(swatchSeed, base, 3.2);

    var stepBase = colorUtils.tonalStep(base, isDark ? 0.036 : -0.022, 1.08);
    var tintSeed = Qt.hsla(hue, isDark ? 0.42 : 0.48, isDark ? 0.24 : 0.88, 1.0);
    var tileBg = colorUtils.mix(tintSeed, stepBase, isDark ? 0.44 : 0.46);
    var tileHover = colorUtils.tonalStep(tileBg, isDark ? 0.055 : -0.045, 1.10);
    var tileSelected = colorUtils.tonalStep(tileBg, isDark ? 0.095 : -0.085, 1.16);
    var tileSelectedHover = colorUtils.tonalStep(tileSelected, isDark ? 0.035 : -0.035, 1.08);
    var tileBorder = Qt.rgba(swatch.r, swatch.g, swatch.b, isDark ? 0.34 : 0.36);
    var tileBorderSelected = colorUtils.ensureReadable(swatch, tileSelected, 3.2);

    var compBg = colorUtils.compositeOver(tileBg, base);
    var compHover = colorUtils.compositeOver(tileHover, base);
    var compSel = colorUtils.compositeOver(tileSelected, base);
    var compSelHover = colorUtils.compositeOver(tileSelectedHover, base);
    var symbolInkSeed = Qt.hsla(hue, isDark ? 0.34 : 0.45, isDark ? 0.92 : 0.16, 1.0);
    var subInkSeed = Qt.hsla(hue, isDark ? 0.22 : 0.32, isDark ? 0.80 : 0.26, 1.0);

    // Ensure readability against the worst-case (closest-lightness) state first,
    // then verify against the base state so all 4 tile states stay >= 5.0 WCAG.
    var symbolColor = colorUtils.ensureReadable(
        colorUtils.ensureReadable(symbolInkSeed, compHover, 5.4), compBg, 5.4
    );
    var subColor = colorUtils.ensureReadable(
        colorUtils.ensureReadable(subInkSeed, compHover, 5.0), compBg, 5.0
    );
    var symbolColorSelected = colorUtils.ensureReadable(
        colorUtils.ensureReadable(symbolInkSeed, compSelHover, 5.4), compSel, 5.4
    );
    var subColorSelected = colorUtils.ensureReadable(
        colorUtils.ensureReadable(subInkSeed, compSelHover, 5.0), compSel, 5.0
    );

    return {
        category: cat,
        swatch: swatch,
        tileBg: tileBg,
        tileHover: tileHover,
        tileSelected: tileSelected,
        tileSelectedHover: tileSelectedHover,
        tileBorder: tileBorder,
        tileBorderSelected: tileBorderSelected,
        symbolColor: symbolColor,
        symbolColorSelected: symbolColorSelected,
        subColor: subColor,
        subColorSelected: subColorSelected,
    };
}

