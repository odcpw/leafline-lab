//! Fixed XML and XHTML (HTML 4) repertoire plus a few common HTML aliases.
//! No declarations in a book can replace or extend these mappings.

pub(super) fn named(name: &str) -> Option<char> {
    // Keep the frequent escapes, punctuation and invisible characters explicit.
    let c = match name {
        "amp" | "AMP" => '&',
        "apos" => '\'',
        "gt" | "GT" => '>',
        "lt" | "LT" => '<',
        "quot" | "QUOT" => '"',
        "nbsp" | "NonBreakingSpace" => '\u{a0}',
        "shy" => '\u{ad}',
        "mdash" => '—',
        "ndash" => '–',
        "hellip" | "mldr" => '…',
        "ldquo" => '“',
        "rdquo" => '”',
        "lsquo" => '‘',
        "rsquo" => '’',
        "ensp" => '\u{2002}',
        "emsp" => '\u{2003}',
        "emsp13" => '\u{2004}',
        "emsp14" => '\u{2005}',
        "numsp" => '\u{2007}',
        "puncsp" => '\u{2008}',
        "thinsp" | "ThinSpace" => '\u{2009}',
        "hairsp" | "VeryThinSpace" => '\u{200a}',
        "ZeroWidthSpace" => '\u{200b}',
        "zwnj" => '\u{200c}',
        "zwj" => '\u{200d}',
        "lrm" => '\u{200e}',
        "rlm" => '\u{200f}',
        "NoBreak" => '\u{2060}',
        _ => return other(name),
    };
    Some(c)
}

// Group the remaining name=character pairs by initial. No map allocation or
// DTD loading, and each lookup visits at most one short row.
fn other(name: &str) -> Option<char> {
    if name.is_empty() {
        return None;
    }
    let row = match name.as_bytes()[0] {
        b'A' => "AElig=Æ Aacute=Á Acirc=Â Agrave=À Alpha=Α Aring=Å Atilde=Ã Auml=Ä",
        b'B' => "Beta=Β",
        b'C' => "COPY=© Ccedil=Ç Chi=Χ",
        b'D' => "Dagger=‡ Delta=Δ",
        b'E' => "ETH=Ð Eacute=É Ecirc=Ê Egrave=È Epsilon=Ε Eta=Η Euml=Ë",
        b'G' => "Gamma=Γ",
        b'I' => "Iacute=Í Icirc=Î Igrave=Ì Iota=Ι Iuml=Ï",
        b'K' => "Kappa=Κ",
        b'L' => "Lambda=Λ",
        b'M' => "Mu=Μ",
        b'N' => "Ntilde=Ñ Nu=Ν",
        b'O' => "OElig=Œ Oacute=Ó Ocirc=Ô Ograve=Ò Omega=Ω Omicron=Ο Oslash=Ø Otilde=Õ Ouml=Ö",
        b'P' => "Phi=Φ Pi=Π Prime=″ Psi=Ψ",
        b'R' => "REG=® Rho=Ρ",
        b'S' => "Scaron=Š Sigma=Σ",
        b'T' => "THORN=Þ TRADE=™ Tau=Τ Theta=Θ",
        b'U' => "Uacute=Ú Ucirc=Û Ugrave=Ù Upsilon=Υ Uuml=Ü",
        b'X' => "Xi=Ξ",
        b'Y' => "Yacute=Ý Yuml=Ÿ",
        b'Z' => "Zeta=Ζ",
        b'a' => "aacute=á acirc=â acute=´ aelig=æ agrave=à alefsym=ℵ alpha=α and=∧ ang=∠ aring=å asymp=≈ atilde=ã auml=ä",
        b'b' => "bdquo=„ beta=β brvbar=¦ bull=• bullet=•",
        b'c' => "cap=∩ ccedil=ç cedil=¸ cent=¢ chi=χ circ=ˆ clubs=♣ cong=≅ copy=© crarr=↵ cup=∪ curren=¤",
        b'd' => "dArr=⇓ dagger=† darr=↓ dash=‐ deg=° delta=δ diams=♦ divide=÷",
        b'e' => "eacute=é ecirc=ê egrave=è empty=∅ epsilon=ε equiv=≡ eta=η eth=ð euml=ë euro=€ exist=∃",
        b'f' => "fnof=ƒ forall=∀ frac12=½ frac14=¼ frac34=¾ frasl=⁄",
        b'g' => "gamma=γ ge=≥",
        b'h' => "hArr=⇔ harr=↔ hearts=♥ hyphen=‐",
        b'i' => "iacute=í icirc=î iexcl=¡ igrave=ì image=ℑ infin=∞ int=∫ iota=ι iquest=¿ isin=∈ iuml=ï",
        b'k' => "kappa=κ",
        b'l' => "lArr=⇐ lambda=λ lang=〈 laquo=« larr=← lceil=⌈ le=≤ lfloor=⌊ lowast=∗ loz=◊ lsaquo=‹",
        b'm' => "macr=¯ micro=µ middot=· minus=− mu=μ",
        b'n' => "nabla=∇ ne=≠ ni=∋ not=¬ notin=∉ nsub=⊄ ntilde=ñ nu=ν",
        b'o' => "oacute=ó ocirc=ô oelig=œ ograve=ò oline=‾ omega=ω omicron=ο oplus=⊕ or=∨ ordf=ª ordm=º oslash=ø otilde=õ otimes=⊗ ouml=ö",
        b'p' => "para=¶ part=∂ permil=‰ perp=⊥ phi=φ pi=π piv=ϖ plusmn=± pound=£ prime=′ prod=∏ prop=∝ psi=ψ",
        b'r' => "rArr=⇒ radic=√ rang=〉 raquo=» rarr=→ rceil=⌉ real=ℜ reg=® rfloor=⌋ rho=ρ rsaquo=›",
        b's' => "sbquo=‚ scaron=š sdot=⋅ sect=§ sigma=σ sigmaf=ς sim=∼ spades=♠ sub=⊂ sube=⊆ sum=∑ sup=⊃ sup1=¹ sup2=² sup3=³ supe=⊇ szlig=ß",
        b't' => "tau=τ there4=∴ theta=θ thetasym=ϑ thorn=þ tilde=˜ times=× trade=™",
        b'u' => "uArr=⇑ uacute=ú uarr=↑ ucirc=û ugrave=ù uml=¨ upsih=ϒ upsilon=υ uuml=ü",
        b'w' => "weierp=℘",
        b'x' => "xi=ξ",
        b'y' => "yacute=ý yen=¥ yuml=ÿ",
        b'z' => "zeta=ζ",
        _ => return None,
    };
    for pair in row.split(' ') {
        let (key, value) = pair.split_once('=')?;
        if key == name {
            return value.chars().next();
        }
    }
    None
}
