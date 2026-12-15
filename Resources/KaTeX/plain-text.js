// Read only the presentation tree. The sibling <annotation> contains the
// original TeX and must never be included in the clipboard text.
window.formulaPlainText = function (math) {
    const upper = { "0":"⁰", "1":"¹", "2":"²", "3":"³", "4":"⁴", "5":"⁵", "6":"⁶", "7":"⁷", "8":"⁸", "9":"⁹",
                    "+":"⁺", "−":"⁻", "=":"⁼", "i":"ⁱ", "n":"ⁿ" };
    const lower = { "0":"₀", "1":"₁", "2":"₂", "3":"₃", "4":"₄", "5":"₅", "6":"₆", "7":"₇", "8":"₈", "9":"₉",
                    "+":"₊", "−":"₋", "=":"₌", "i":"ᵢ", "j":"ⱼ", "n":"ₙ", "k":"ₖ", "x":"ₓ" };
    const accents = { "^":"\u0302", "~":"\u0303", "˙":"\u0307", "¨":"\u0308", "‾":"\u0305", "⃗":"\u20d7" };
    const sets = { C:"ℂ", H:"ℍ", N:"ℕ", P:"ℙ", Q:"ℚ", R:"ℝ", Z:"ℤ" };
    const large = /^[∑∏∐∫∬∭∮∯∰⋃⋂⋀⋁⨀⨁⨂⨄⨆]/u;

    function script(text, high) {
        if (high && /^′+$/.test(text)) return text;
        const glyphs = high ? upper : lower;
        const chars = Array.from(text.replaceAll(" ", ""));
        if (chars.every(c => glyphs[c])) return chars.map(c => glyphs[c]).join("");
        return (high ? "^" : "_") + (Array.from(text).length === 1 ? text : "(" + text + ")");
    }

    function unwrap(node) {
        while (["mstyle", "mpadded", "mrow"].includes(node.localName) && node.children.length === 1)
            node = node.firstElementChild;
        return node;
    }

    // Keep the scope of a fraction bar, radical or exponent when flattened.
    function operand(node, text, asBase = false) {
        node = unwrap(node);
        if (node.localName === "mrow" && node.firstElementChild?.getAttribute("fence") === "true"
            && node.lastElementChild?.getAttribute("fence") === "true") return text;
        if (!asBase && /^[d∂][²³]?\p{L}[²³]?$/u.test(text)) return text;
        if (asBase && ["msqrt", "mroot", "msup", "msub", "msubsup"].includes(node.localName))
            return "(" + text + ")";
        return ["mrow", "mfrac", "mstyle", "mtable"].includes(node.localName) ? "(" + text + ")" : text;
    }

    function row(nodes, parts) {
        if (nodes.length === 3 && nodes[1].localName === "mfrac" && nodes[1].getAttribute("linethickness") === "0px"
            && parts[0] === "(" && parts[2] === ")") return "C(" + parts[1] + ")";

        let result = "", before = "";
        const integral = parts.some(part => /^[∫∬∭∮∯∰]/.test(part));
        for (let i = 0; i < nodes.length; i++) {
            let part = parts[i];
            const next = parts[i + 1] || "";
            const unary = !before || /[+−=<>≤≥≈×⋅÷/([{,]/.test(before);
            if (nodes[i].localName === "mo") {
                if (part === "\u2061") part = !next || next.startsWith("(") ? "" : " ";
                else if ((part === "," || part === ";") && !/^\p{Script=Han}/u.test(next)) part += " ";
                else if (/^[=<>≠≤≥≈≡≃≅≪≫×⋅÷∗∈∉∩∪⊂⊃⊆⊇⊗⊕∧∨⇒⇔→↔∝]/u.test(part)
                    || (!unary && /^[+−±∓]$/.test(part))) part = " " + part + " ";
            }
            // Adjacent factors must not become part of the denominator.
            if (unwrap(nodes[i]).localName === "mfrac" && (!unary || next && !/^[)\]}+−=<>≤≥×⋅÷,;]/.test(next)))
                part = "(" + part + ")";
            if (integral && part === "d" && !unary && /^\p{L}/u.test(next)) part = " d";
            if (large.test(part) || nodes[i].firstElementChild?.lastElementChild?.textContent === "\u2061")
                part += " ";
            before = part.trimEnd().slice(-1) || before;
            result += part;
        }
        return result;
    }

    function read(node) {
        const kind = node.localName;
        if (kind === "math" || kind === "semantics") return read(node.firstElementChild);
        if (kind === "mspace") return " ";
        if (kind === "mphantom") return "";
        if (["mi", "mo", "mn", "mtext"].includes(kind)) {
            const value = node.textContent;
            return node.getAttribute("mathvariant") === "double-struck" && Object.hasOwn(sets, value) ? sets[value] : value;
        }
        const nodes = Array.from(node.children);
        const parts = nodes.map(read);
        const [a, b, c] = parts;
        switch (kind) {
            case "mstyle": case "mpadded": case "mtd": case "mrow": return row(nodes, parts);
            case "mfrac":
                if (node.getAttribute("linethickness") === "0px") {
                    if (node.previousElementSibling?.textContent !== "(" || node.nextElementSibling?.textContent !== ")")
                        throw Error();
                    return a + ", " + b;
                }
                return operand(nodes[0], a) + "/" + operand(nodes[1], b);
            case "msqrt": return "√" + operand(nodes[0], a);
            case "mroot":
                if (b === "3" || b === "4") return (b === "3" ? "∛" : "∜") + operand(nodes[0], a);
                return "root(" + b + ", " + a + ")";
            case "munder": case "mover": case "munderover":
                if (kind === "mover" && node.getAttribute("accent") === "true" && accents[b] && Array.from(a).length === 1)
                    return a + accents[b];
                if (!large.test(a) && !/^(lim|max|min|sup|inf|argmin|argmax)$/.test(a)) throw Error();
                // Fall through for limits on large operators.
            case "msub": case "msup": case "msubsup": {
                const base = nodes[0].lastElementChild?.textContent === "\u2061" ? a : operand(nodes[0], a, true);
                const high = kind === "msup" || kind === "mover";
                return base + script(b, high) + (c ? script(c, true) : "");
            }
            case "mtr": return parts.join(node.parentElement.getAttribute("columnspacing") === "0em" ? " " : ", ").trim();
            case "mtable":
                if (node.hasAttribute("columnlines") || node.hasAttribute("rowlines")) throw Error();
                if (node.getAttribute("columnspacing") === "0em" || !node.previousElementSibling) return parts.join("\n");
                return parts.join("; ") + (node.previousElementSibling.textContent === "{" && !node.nextElementSibling ? "}" : "");
            default: throw Error();
        }
    }

    try {
        return read(math).replace(/[^\S\n]+/g, " ").trim();
    } catch (_) {
        // Unsupported layout: keep the rendered equation and other formats available.
        return "";
    }
};
