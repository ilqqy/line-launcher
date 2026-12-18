.pragma library
// Adapted from Kalkaro/aial, see licenses/aial-MIT.txt.
// Only complete arithmetic expressions qualify. Never evaluate input as JS.
function calculate(text) {
    if (!text || text.length > 256 || !/\d/.test(text) || !/[-+*\/^%!×x÷]/.test(text)
            || /[^\d.,\s()+*\/^%!×x÷-]/.test(text) || /\d\s+\d/.test(text)) return null;
    const tokens = text.replace(/\s+/g, "").replace(/[×x]/g, "*").replace(/÷/g, "/").replace(/,/g, ".")
        .match(/\d+\.?\d*|\.\d+|./g);
    if (!tokens)
        return null;
    let at = 0;
    let fail = false;
    function primary() {
        let token = tokens[at++];
        if (token === "(") {
            let value = sum();
            if (tokens[at++] !== ")")
                fail = true;
            return value;
        }
        if (token === "-") return -power();
        if (token === "+") return power();
        if (token !== undefined && /^(\d|\.\d)/.test(token)) return parseFloat(token);
        fail = true;
        return 0;
    }
    // n! for a whole n from 0 to 170, the last whose factorial fits in a double.
    function postfix() {
        let value = primary();
        while (tokens[at] === "!") {
            at++;
            if (!Number.isInteger(value) || value < 0 || value > 170) {
                fail = true;
                return 0;
            }
            let result = 1;
            for (let i = 2; i <= value; i++)
                result *= i;
            value = result;
        }
        return value;
    }
    function power() {
        let base = postfix();
        if (tokens[at] === "^") {
            at++;
            return Math.pow(base, power());
        }
        return base;
    }
    function product() {
        let value = power();
        while (tokens[at] === "*" || tokens[at] === "/" || tokens[at] === "%") {
            let op = tokens[at++];
            let right = power();
            value = op === "*" ? value * right : op === "/" ? value / right : value % right;
        }
        return value;
    }
    function sum() {
        let value = product();
        while (tokens[at] === "+" || tokens[at] === "-") {
            let op = tokens[at++];
            let right = product();
            value = op === "+" ? value + right : value - right;
        }
        return value;
    }
    let value = sum();
    if (fail || at !== tokens.length || !isFinite(value))
        return null;
    return String(parseFloat(value.toPrecision(12)));
}
