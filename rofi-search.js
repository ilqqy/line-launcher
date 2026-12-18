.pragma library

// Port of Rofi 2.x drun filter + sort (helper.c + drun.c)
// Defaults match stock rofi -dump-config:
//   matching: normal, normalize-match: false, tokenize: true, sort: false
//   sorting-method: normal, drun-match-fields: name,generic,exec,categories,keywords

var FUZZY_SCORER_MAX_LENGTH = 256;
var MIN_SCORE = -2147483647;
var LEADING_GAP_SCORE = -4;
var GAP_SCORE = -5;
var WORD_START_SCORE = 50;
var NON_WORD_SCORE = 40;
var CAMEL_SCORE = WORD_START_SCORE + GAP_SCORE - 1;
var CONSECUTIVE_SCORE = WORD_START_SCORE + GAP_SCORE;
var PATTERN_NON_START_MULTIPLIER = 1;
var PATTERN_START_MULTIPLIER = 2;

var DEFAULT_MATCH_FIELDS = {
    name: true,
    generic: true,
    exec: true,
    categories: true,
    keywords: true,
    comment: false
};

function optionValue(options, key, fallback) {
    if (!options || options[key] === undefined)
        return fallback;
    return options[key];
}

function toCodePoints(text) {
    var points = [];
    var str = String(text || "");
    for (var i = 0; i < str.length; ) {
        var cp = str.codePointAt(i);
        points.push(String.fromCodePoint(cp));
        i += cp > 0xffff ? 2 : 1;
    }
    return points;
}

// helper.c utf8_helper_simplify_string
function simplifyString(text) {
    if (!text)
        return "";

    var out = "";
    var chars = toCodePoints(text);
    for (var i = 0; i < chars.length; i++) {
        var decomposed = chars[i].normalize("NFD");
        out += decomposed.charAt(0);
    }
    return out;
}

function escapeRegex(input) {
    return String(input).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// helper.c glob_to_regex
function globToRegex(input) {
    var escaped = escapeRegex(input);
    var chars = toCodePoints(escaped);
    var pattern = "";

    for (var i = 0; i < chars.length; i++) {
        var ch = chars[i];
        if (ch === "\\" && i + 1 < chars.length) {
            var next = chars[i + 1];
            if (next === "*") {
                pattern += ".";
                i++;
                continue;
            }
            if (next === "?") {
                pattern += "S";
                i++;
                continue;
            }
        }
        pattern += ch;
    }

    return pattern;
}

// helper.c fuzzy_to_regex
function fuzzyToRegex(input) {
    var escaped = escapeRegex(input);
    var chars = toCodePoints(escaped);
    if (chars.length === 0)
        return ".*";

    var pattern = "";
    for (var i = 0; i < chars.length; i++) {
        if (i > 0)
            pattern += ".*?";

        if (chars[i] === "\\" && i + 1 < chars.length) {
            pattern += "(" + chars[i] + chars[i + 1] + ")";
            i++;
        } else {
            pattern += "(" + chars[i] + ")";
        }
    }

    return pattern;
}

function prefixRegex(input) {
    return "\\b" + escapeRegex(input);
}

function compileRegex(source, options) {
    var normalizeMatch = optionValue(options, "normalizeMatch", false) === true;
    var caseSensitive = optionValue(options, "caseSensitive", false) === true;
    var pattern = normalizeMatch ? simplifyString(source) : source;
    var flags = caseSensitive ? "" : "i";

    try {
        return new RegExp(pattern, flags);
    } catch (e) {
        return new RegExp(escapeRegex(pattern), flags);
    }
}

// helper.c create_regex
function createRegex(input, options) {
    var negateChar = optionValue(options, "matchingNegateChar", "-");
    var invert = 0;
    var token = String(input || "");

    if (negateChar && negateChar.length > 0 && token.charAt(0) === negateChar) {
        invert = 1;
        token = token.slice(1);
    }

    var method = optionValue(options, "matchingMethod", "normal");
    var normalizeMatch = optionValue(options, "normalizeMatch", false) === true;
    var source = normalizeMatch ? simplifyString(token) : token;
    var pattern;

    switch (method) {
    case "glob":
        pattern = globToRegex(source);
        break;
    case "regex":
        pattern = source;
        break;
    case "fuzzy":
        pattern = fuzzyToRegex(source);
        break;
    case "prefix":
        pattern = prefixRegex(source);
        break;
    case "normal":
    default:
        pattern = escapeRegex(source);
        break;
    }

    return {
        regex: compileRegex(pattern, options),
        invert: invert
    };
}

// helper.c helper_tokenize
function createTokens(pattern, options) {
    if (!pattern)
        return [];

    var tokenize = optionValue(options, "tokenize", true) !== false;
    if (!tokenize)
        return [createRegex(pattern, options)];

    var parts = String(pattern).trim().split(/\s+/).filter(function(part) {
        return part.length > 0;
    });

    var tokens = [];
    for (var i = 0; i < parts.length; i++)
        tokens.push(createRegex(parts[i], options));
    return tokens;
}

// helper.c helper_token_match
function helperTokenMatch(token, text, options) {
    if (!text)
        return false;

    var normalizeMatch = optionValue(options, "normalizeMatch", false) === true;
    var haystack = normalizeMatch ? simplifyString(text) : String(text);
    var match = true;

    token.regex.lastIndex = 0;
    match = token.regex.test(haystack);
    if (token.invert)
        match = !match;

    return match;
}

function matchTokenOnList(token, values, options) {
    for (var i = 0; i < values.length; i++) {
        if (values[i] && helperTokenMatch(token, values[i], options))
            return true;
    }
    return false;
}

function resolveMatchFields(options) {
    if (options && options.matchFields)
        return options.matchFields;
    return DEFAULT_MATCH_FIELDS;
}

// drun.c drun_token_match
function drunTokenMatch(tokens, app, options) {
    if (!tokens || tokens.length === 0)
        return false;

    var fields = resolveMatchFields(options);

    for (var t = 0; t < tokens.length; t++) {
        var token = tokens[t];
        // Negation applies to the union of fields, including every list item.
        var positive = { regex: token.regex, invert: 0 };
        var matched = (fields.name && helperTokenMatch(positive, app.name, options))
            || (fields.generic && helperTokenMatch(positive, app.genericName, options))
            || (fields.exec && helperTokenMatch(positive, app.exec, options))
            || (fields.categories && matchTokenOnList(positive, app.categories || [], options))
            || (fields.keywords && matchTokenOnList(positive, app.keywords || [], options))
            || (fields.comment && helperTokenMatch(positive, app.comment, options));

        if (token.invert ? matched : !matched)
            return false;
    }

    return true;
}

// Best rank among fields that satisfy a single token (lower = stronger match).
function tokenFieldRank(token, app, options) {
    var fields = resolveMatchFields(options);
    var best = 999;

    if (fields.name && app.name && helperTokenMatch(token, app.name, options))
        best = Math.min(best, 0);
    if (fields.generic && app.genericName && helperTokenMatch(token, app.genericName, options))
        best = Math.min(best, 1);
    if (fields.keywords && app.keywords && app.keywords.length) {
        if (matchTokenOnList(token, app.keywords, options))
            best = Math.min(best, 2);
    }
    if (fields.categories && app.categories && app.categories.length) {
        if (matchTokenOnList(token, app.categories, options))
            best = Math.min(best, 3);
    }
    if (fields.comment && app.comment && helperTokenMatch(token, app.comment, options))
        best = Math.min(best, 4);
    if (fields.exec && app.exec && helperTokenMatch(token, app.exec, options))
        best = Math.min(best, 5);

    return best;
}

// Weakest token rank across all tokens — exec-only matches sort below name matches.
function matchFieldRank(tokens, app, options) {
    var worst = 0;

    for (var t = 0; t < tokens.length; t++) {
        if (tokens[t].invert) continue;
        var rank = tokenFieldRank(tokens[t], app, options);
        if (rank === 999)
            return 999;
        if (rank > worst)
            worst = rank;
    }

    return worst;
}

function getCharacterClass(ch) {
    if (ch.length !== 1)
        return "NON_WORD";
    if (ch.toLowerCase() !== ch.toUpperCase())
        return ch === ch.toLowerCase() ? "LOWER" : "UPPER";
    if (/\d/.test(ch))
        return "DIGIT";
    return "NON_WORD";
}

function getScoreFor(prev, curr) {
    if (prev === "NON_WORD" && curr !== "NON_WORD")
        return WORD_START_SCORE;
    if ((prev === "LOWER" && curr === "UPPER") || (prev !== "DIGIT" && curr === "DIGIT"))
        return CAMEL_SCORE;
    if (curr === "NON_WORD")
        return NON_WORD_SCORE;
    return 0;
}

// helper.c rofi_scorer_fuzzy_evaluate (sorting-method fzf)
function fuzzyEvaluate(pattern, str, caseSensitive) {
    var patternChars = toCodePoints(pattern).filter(function(ch) { return !/\s/.test(ch); });
    var strChars = toCodePoints(str);
    var slen = strChars.length;
    var plen = patternChars.length;

    if (slen > FUZZY_SCORER_MAX_LENGTH)
        return -MIN_SCORE;
    if (plen === 0)
        return 0;

    var score = new Array(slen);
    var dp = new Array(slen);
    for (var d = 0; d < slen; d++)
        dp[d] = MIN_SCORE;

    var prev = "NON_WORD";
    for (var si = 0; si < slen; si++) {
        var cur = getCharacterClass(strChars[si]);
        score[si] = getScoreFor(prev, cur);
        prev = cur;
    }

    var pfirst = true;
    var pstart = true;

    for (var pi = 0; pi < plen; pi++) {
        var pc = patternChars[pi];
        if (/\s/.test(pc)) {
            pstart = true;
            continue;
        }

        var uleft = 0;
        var ulefts = 0;
        var lefts = MIN_SCORE;

        for (si = 0; si < slen; si++) {
            var left = dp[si];
            lefts = Math.max(lefts + GAP_SCORE, left);
            var sc = strChars[si];
            var matches = caseSensitive
                ? pc === sc
                : pc.toLowerCase() === sc.toLowerCase();

            if (matches) {
                var multiplier = pstart ? PATTERN_START_MULTIPLIER : PATTERN_NON_START_MULTIPLIER;
                var tScore = score[si] * multiplier;
                dp[si] = pfirst
                    ? LEADING_GAP_SCORE * si + tScore
                    : Math.max(uleft + CONSECUTIVE_SCORE, ulefts + tScore);
            } else {
                dp[si] = MIN_SCORE;
            }

            uleft = left;
            ulefts = lefts;
        }

        pfirst = false;
        pstart = false;
    }

    lefts = MIN_SCORE;
    for (si = 0; si < slen; si++)
        lefts = Math.max(lefts + GAP_SCORE, dp[si]);

    return -lefts;
}

// helper.c levenshtein (sorting-method normal)
function levenshtein(needle, haystack, caseSensitive) {
    var needleChars = toCodePoints(needle);
    var haystackChars = toCodePoints(haystack);
    var needleLen = needleChars.length;
    var haystackLen = haystackChars.length;

    if (needleLen === 0)
        return haystackLen;

    var column = new Array(needleLen + 1);
    for (var y = 0; y < needleLen; y++)
        column[y] = y;
    column[needleLen] = needleLen;

    for (var x = 1; x <= haystackLen; x++) {
        var haystackChar = caseSensitive
            ? haystackChars[x - 1]
            : haystackChars[x - 1].toLowerCase();
        column[0] = x;
        var lastdiag = x - 1;

        for (var y = 1; y <= needleLen; y++) {
            var needleChar = caseSensitive
                ? needleChars[y - 1]
                : needleChars[y - 1].toLowerCase();
            var olddiag = column[y];
            column[y] = Math.min(
                column[y] + 1,
                column[y - 1] + 1,
                lastdiag + (needleChar === haystackChar ? 0 : 1)
            );
            lastdiag = olddiag;
        }
    }

    return column[needleLen];
}

function completionName(app) {
    return app.name || "";
}

function providerPriority(entry) {
    if (!entry || !entry.source)
        return 0;

    var value = Number(entry.source.resultPriority);
    return isNaN(value) ? 0 : value;
}

// Empty application search is intentionally history-only, while dmenu must
// preserve and display the caller's input immediately. A prefixed provider
// owns its own empty ordering policy.
function emptyOrderMode(activeProvider, dmenuMode) {
    if (activeProvider !== null && activeProvider !== undefined)
        return activeProvider.orderWhenEmpty;
    return dmenuMode ? "asIs" : "history";
}

function desktopIdForApp(app) {
    if (!app || !app.entry)
        return "";
    return app.entry.id || "";
}

// rofi3.druncache format: "{score} {desktop_id}\n" (history.c / drun.c)
var DEFAULT_DRUN_HISTORY_SIZE = 25;

function parseDrunHistoryEntries(text) {
    var entries = [];
    if (!text)
        return entries;

    var lines = String(text).split("\n");
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim();
        if (!line)
            continue;

        var spaceAt = line.indexOf(" ");
        if (spaceAt <= 0)
            continue;

        var index = parseInt(line.slice(0, spaceAt), 10);
        var desktopId = line.slice(spaceAt + 1).trim();
        if (!isNaN(index) && desktopId)
            entries.push({ index: index, id: desktopId });
    }

    return entries;
}

function parseDrunHistory(text) {
    var map = {};
    var entries = parseDrunHistoryEntries(text);

    // drun.c get_apps_history: sort_index = length - line_index
    for (var i = 0; i < entries.length; i++)
        map[entries[i].id] = entries.length - i;

    return map;
}

// history.c history_set + __history_write_element_list
function recordDrunLaunch(cacheText, desktopId, maxSize) {
    if (!desktopId)
        return cacheText || "";

    var limit = maxSize !== undefined ? maxSize : DEFAULT_DRUN_HISTORY_SIZE;
    var list = parseDrunHistoryEntries(cacheText);
    var maxIndex = 0;

    for (var i = list.length - 1; i >= 0; i--) {
        if (list[i].id === desktopId)
            list.splice(i, 1);
        else if (list[i].index > maxIndex)
            maxIndex = list[i].index;
    }

    list.unshift({ index: maxIndex + 1, id: desktopId });

    list.sort(function(a, b) {
        return b.index - a.index;
    });

    if (list.length > limit)
        list = list.slice(0, limit);

    if (list.length === 0)
        return "";

    var minValue = list[list.length - 1].index;
    var lines = [];
    for (var j = 0; j < list.length; j++)
        lines.push(String(list[j].index - minValue) + " " + list[j].id);

    return lines.join("\n") + "\n";
}

function historySortIndex(app, historyMap) {
    if (!historyMap)
        return null;
    if (app && app.entry && app.entry.source && app.entry.source.usesDrunHistory === false)
        return null;

    var id = desktopIdForApp(app);
    if (!id)
        return null;

    if (historyMap[id] !== undefined)
        return historyMap[id];

    if (id.indexOf(".desktop") === -1 && historyMap[id + ".desktop"] !== undefined)
        return historyMap[id + ".desktop"];

    var slashAt = id.lastIndexOf("/");
    var base = slashAt >= 0 ? id.slice(slashAt + 1) : id;
    if (historyMap[base] !== undefined)
        return historyMap[base];

    return null;
}

// drun.c drun_int_sort_list + get_apps_history
function sortApplicationsLikeRofi(applications, historyMap) {
    var items = [];

    for (var i = 0; i < applications.length; i++) {
        items.push({
            app: applications[i],
            hist: historySortIndex(applications[i], historyMap)
        });
    }

    items.sort(function(a, b) {
        var aInHistory = a.hist !== null;
        var bInHistory = b.hist !== null;

        if (aInHistory && bInHistory)
            return b.hist - a.hist;
        if (aInHistory)
            return -1;
        if (bInHistory)
            return 1;

        return completionName(a.app).localeCompare(completionName(b.app));
    });

    var sorted = [];
    for (var j = 0; j < items.length; j++)
        sorted.push(items[j].app);
    return sorted;
}

function sortDistance(pattern, text, options) {
    var caseSensitive = optionValue(options, "caseSensitive", false) === true;
    var method = optionValue(options, "sortingMethod", "normal");

    if (method === "fzf")
        return fuzzyEvaluate(pattern, text, caseSensitive);

    return levenshtein(pattern, text, caseSensitive);
}

function prepareApplication(entry) {
    return {
        name: entry.name || "",
        genericName: entry.genericName || "",
        exec: entry.execString || "",
        categories: entry.categories ? Array.from(entry.categories) : [],
        keywords: entry.keywords ? Array.from(entry.keywords) : [],
        comment: entry.comment || "",
        entry: entry
    };
}

function parseMatchFields(spec) {
    if (!spec || spec === "all") {
        return {
            name: true,
            generic: true,
            exec: true,
            categories: true,
            keywords: true,
            comment: true
        };
    }

    var enabled = {
        name: false,
        generic: false,
        exec: false,
        categories: false,
        keywords: false,
        comment: false
    };

    spec.split(/[,#]/).map(function(part) { return part.trim().toLowerCase(); }).forEach(function(part) {
        if (part === "name")
            enabled.name = true;
        else if (part === "generic")
            enabled.generic = true;
        else if (part === "exec")
            enabled.exec = true;
        else if (part === "categories")
            enabled.categories = true;
        else if (part === "keywords")
            enabled.keywords = true;
        else if (part === "comment")
            enabled.comment = true;
    });

    return enabled;
}

// AIAL's posting-list idea, limited to static application/action records.
// The smallest matching list is only a prefilter. The rofi field matcher
// still checks every token, including exclusions, before we emit a result.
function indexRecords(records, history) {
    var ordered = sortApplicationsLikeRofi(records, history);
    var postings = new Map();
    for (var i = 0; i < ordered.length; i++) {
        var app = ordered[i];
        var text = [app.name, app.genericName, app.exec, app.comment]
            .concat(app.categories, app.keywords).join(" ").toLowerCase();
        for (var j = 0; j < text.length; j++) {
            for (var len = 1; len <= 2 && j + len <= text.length; len++) {
                var key = text.slice(j, j + len);
                var list = postings.get(key);
                if (!list) postings.set(key, list = []);
                if (list[list.length - 1] !== app) list.push(app);
            }
        }
    }
    return { ordered: ordered, postings: postings };
}

function indexedMatches(query, index, options) {
    var words = query.toLowerCase().trim().split(/\s+/);
    var candidates = index.ordered;
    for (var i = 0; i < words.length; i++) {
        var word = words[i];
        if (word[0] === "-" || /[^\x20-\x7e]/.test(word)) continue;
        var size = Math.min(2, word.length);
        for (var j = 0; j + size <= word.length; j++) {
            var list = index.postings.get(word.slice(j, j + size));
            if (!list) return [];
            if (list.length < candidates.length) candidates = list;
        }
    }
    var tokens = createTokens(query, options);
    var buckets = [[], [], [], [], [], []];
    for (var k = 0; k < candidates.length; k++) {
        var record = candidates[k];
        if (!drunTokenMatch(tokens, record, options)) continue;
        var rank = options.preferNameMatch ? matchFieldRank(tokens, record, options) : 0;
        buckets[rank].push(record.entry);
    }
    return [].concat.apply([], buckets);
}

function searchCatalog(query, index, options) {
    var fields = { matchFields: parseMatchFields(options.matchFieldsSpec),
        preferNameMatch: options.preferNameMatch };
    var direct = indexedMatches(query, index, fields);
    if (direct.length) return direct;
    var alternate = oppositeKeyboardLayout(query);
    return alternate ? indexedMatches(alternate, index, fields) : [];
}

function search(query, applications, options) {
    var trimmed = (query || "").trim();
    if (trimmed.length === 0)
        return [];

    var searchOptions = {
        matchingMethod: "normal",
        caseSensitive: false,
        normalizeMatch: false,
        tokenize: true,
        sort: false,
        sortingMethod: "normal",
        matchingNegateChar: "-"
    };

    if (options) {
        if (options.matchingMethod !== undefined)
            searchOptions.matchingMethod = options.matchingMethod;
        if (options.caseSensitive !== undefined)
            searchOptions.caseSensitive = options.caseSensitive;
        if (options.normalizeMatch !== undefined)
            searchOptions.normalizeMatch = options.normalizeMatch;
        if (options.tokenize !== undefined)
            searchOptions.tokenize = options.tokenize;
        if (options.sort !== undefined)
            searchOptions.sort = options.sort;
        if (options.sortingMethod !== undefined)
            searchOptions.sortingMethod = options.sortingMethod;
        if (options.matchingNegateChar !== undefined)
            searchOptions.matchingNegateChar = options.matchingNegateChar;
        if (options.matchFieldsSpec !== undefined)
            searchOptions.matchFields = parseMatchFields(options.matchFieldsSpec);
        if (options.matchFields !== undefined)
            searchOptions.matchFields = options.matchFields;
    }

    var tokens = createTokens(trimmed, searchOptions);
    if (tokens.length === 0)
        return [];

    var useDrunHistory = true;
    if (options && options.useDrunHistory === false)
        useDrunHistory = false;

    // A command-only source already supplies the exact text first, followed
    // by history in recency order. No alphabetical or history sort is needed.
    if (options && options.commandsOnly) {
        var commandOptions = { matchingMethod: "normal", matchingNegateChar: "", matchFields: { name: true } };
        var parts = createTokens(trimmed, commandOptions);
        return applications.filter(function(app) {
            return drunTokenMatch(parts, app, commandOptions);
        }).map(function(app) { return app.entry; });
    }

    var appList = applications;
    if (useDrunHistory && options && options.drunHistory)
        appList = sortApplicationsLikeRofi(applications, options.drunHistory);

    var literalOptions = { matchingMethod: "normal", matchingNegateChar: "", matchFields: { name: true } };
    var literalTokens;
    var results = [];

    for (var i = 0; i < appList.length; i++) {
        var app = appList[i];
        var literal = app.entry && app.entry.source && app.entry.source.literalMatching;
        if (literal && !literalTokens) literalTokens = createTokens(trimmed, literalOptions);
        var matchOptions = literal ? literalOptions : searchOptions;
        var matchTokens = literal ? literalTokens : tokens;
        if (!drunTokenMatch(matchTokens, app, matchOptions))
            continue;

        var sortText = completionName(app);
        results.push({
            app: app,
            entry: app.entry,
            index: i,
            fieldRank: matchFieldRank(matchTokens, app, matchOptions),
            distance: searchOptions.sort
                ? sortDistance(trimmed, sortText, searchOptions)
                : i
        });
    }

    if (searchOptions.sort) {
        results.sort(function(a, b) {
            if (a.distance !== b.distance)
                return a.distance - b.distance;
            return completionName(a.entry).localeCompare(completionName(b.entry));
        });
    } else {
        var preferNameMatch = true;
        if (options && options.preferNameMatch === false)
            preferNameMatch = false;

        if (preferNameMatch) {
            var historyMap = (options && options.drunHistory) ? options.drunHistory : null;

            results.sort(function(a, b) {
                if (a.fieldRank !== b.fieldRank)
                    return a.fieldRank - b.fieldRank;

                if (historyMap) {
                    var ha = historySortIndex(a.app, historyMap);
                    var hb = historySortIndex(b.app, historyMap);
                    var aInHistory = ha !== null;
                    var bInHistory = hb !== null;

                    if (aInHistory && bInHistory && ha !== hb)
                        return hb - ha;
                    if (aInHistory !== bInHistory)
                        return aInHistory ? -1 : 1;
                }

                return completionName(a.app).localeCompare(completionName(b.app));
            });
        }
    }

    // Preserve Rofi's ordering inside each provider, but let the provider
    // decide which class of result is presented first. Array.sort stability
    // differs between older QML JS engines, so retain the post-Rofi position
    // explicitly as the tie-breaker.
    for (var r = 0; r < results.length; r++)
        results[r].rankIndex = r;

    results.sort(function(a, b) {
        var priorityDifference = providerPriority(a.entry) - providerPriority(b.entry);
        if (priorityDifference === 0 && a.entry.source && a.entry.source === b.entry.source
                && a.entry.source.preserveOrder)
            return a.entry.order - b.entry.order;
        return priorityDifference !== 0 ? priorityDifference : a.rankIndex - b.rankIndex;
    });

    return results.map(function(result) { return result.entry; });
}

// Convert the physical keys between English QWERTY and Russian ЙЦУКЕН.
// Only a query with letters from one layout is eligible; mixed-language
// searches should continue to mean exactly what was typed.
function oppositeKeyboardLayout(query) {
    var text = String(query || "");
    var hasEnglish = /[a-z]/i.test(text);
    var hasRussian = /[а-яё]/i.test(text);
    if (hasEnglish === hasRussian)
        return "";

    var english = "`qwertyuiop[]asdfghjkl;'zxcvbnm,./";
    var russian = "ёйцукенгшщзхъфывапролджэячсмитьбю.";
    var from = hasRussian ? russian : english;
    var to = hasRussian ? english : russian;
    var converted = "";

    for (var i = 0; i < text.length; i++) {
        var ch = text.charAt(i);
        var index = from.indexOf(ch.toLowerCase());
        var mapped = index < 0 ? ch : to.charAt(index);
        converted += ch !== ch.toLowerCase() ? mapped.toUpperCase() : mapped;
    }

    return converted === text ? "" : converted;
}

// Keep ordinary matches first within their provider. If the only direct
// results are literal command candidates, try the other layout against apps
// and actions, then place those suggestions above the raw command.
function searchWithKeyboardFallback(query, applications, options) {
    var direct = search(query, applications, options);
    var hasDirectSuggestion = direct.some(function(entry) {
        return !(entry.source && entry.source.literalMatching);
    });
    if (hasDirectSuggestion)
        return direct;

    var alternate = oppositeKeyboardLayout(query);
    if (!alternate)
        return direct;

    var suggestions = applications.filter(function(app) {
        return !(app.entry && app.entry.source && app.entry.source.literalMatching);
    });
    var recovered = search(alternate, suggestions, options);
    if (recovered.length === 0)
        return direct;

    var combined = recovered.concat(direct).map(function(entry, index) {
        return { entry: entry, index: index };
    });
    combined.sort(function(a, b) {
        var priority = providerPriority(a.entry) - providerPriority(b.entry);
        return priority !== 0 ? priority : a.index - b.index;
    });
    return combined.map(function(result) { return result.entry; });
}
