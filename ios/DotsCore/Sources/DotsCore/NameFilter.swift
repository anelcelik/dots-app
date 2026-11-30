import Foundation

/// Keeps rude names off the board. A name with a swear word or slur in it
/// (English, Bosnian/Croatian/Serbian, Czech, German, Spanish) isn't taken
/// as your own or a local player's name, and someone else's online (where
/// the web game can send anything) shows as "Player N" instead.
///
/// Case, accents, spaces, dots, stretched letters and l33t-speak don't hide
/// a word: "F.u.C.k", "SH1T", "fuuuck" and "kúrac" are all caught. Words
/// that also sit inside ordinary names ("ass" in "Cassie", "peder" in
/// "Pedersen") only count as a whole word of the name.
public enum NameFilter {
  /// Caught anywhere in the name, spaces and dots ignored.
  static let stems: [String] = [
    // English
    "fuck", "fuk", "fvck", "phuck", "shit", "cunt", "bitch", "biatch", "whore",
    "slut", "nigger", "nigga", "faggot", "retard", "rapist", "asshole",
    "arsehole", "wanker", "dickhead", "cocksucker", "bastard", "penis",
    "vagina", "porn", "jizz", "dildo", "hitler", "pedophile", "siegheil",
    // Bosnian / Croatian / Serbian
    "jebem", "jebi", "jebo", "jeben", "kurac", "kurc", "picka", "pizda",
    "kurva", "govno", "sranje", "drolja", "kucka", "balija", "ustasa", "cetnik",
    // Czech
    "hovno", "zmrd", "kurv", "prdel", "sukat", "mrdat", "jebat",
    // German
    "scheis", "fotze", "wichser", "hurensohn", "arschloch", "schlampe",
    "missgeburt", "ficken", "ficker", "spast", "neger",
    // Spanish
    "puta", "puto", "mierda", "cabron", "pendejo", "gilipollas", "maricon",
    "joder", "verga", "chinga", "follar",
  ]

  /// Caught only as a whole word of the name.
  static let words: Set<String> = [
    "ass", "arse", "dick", "cock", "tit", "tits", "fag", "cum", "sex", "nazi",
    "kkk", "anal", "piss", "peder", "kokot", "fick", "pica", "cono", "culo",
    "polla", "zorra",
  ]

  public static func isOffensive(_ name: String) -> Bool {
    let tokens = letterTokens(name)
    let joined = runs(tokens.joined())
    if stemRuns.contains(where: { contains(joined, $0) }) { return true }
    return tokens.contains { token in
      words.contains(token) || words.contains(squeezed(token))
    }
  }

  /// [player] as others see it: its own name, or "Player N" for a rude one.
  public static func clean(_ player: Player) -> Player {
    guard isOffensive(player.name) else { return player }
    var shown = player
    shown.name = "Player \(player.seat + 1)"
    return shown
  }

  // MARK: - Matching

  private static let leet: [Character: Character] = [
    "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "8": "b",
    "9": "g", "@": "a", "$": "s", "!": "i", "|": "i", "+": "t", "€": "e",
  ]

  private static let letters: [Character: String] = [
    "ß": "ss", "đ": "dj", "ł": "l", "ø": "o", "æ": "ae", "œ": "oe",
  ]

  /// The name's words in plain lowercase a–z: accents dropped, l33t undone;
  /// anything else separates words.
  static func letterTokens(_ name: String) -> [String] {
    var plain = ""
    for ch in name.lowercased() {
      if let s = letters[ch] { plain += s } else { plain.append(ch) }
    }
    let folded = plain.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    var tokens: [String] = []
    var current = ""
    for ch in folded {
      let c = leet[ch] ?? ch
      if c.isASCII, c.isLetter {
        current.append(c)
      } else if !current.isEmpty {
        tokens.append(current)
        current = ""
      }
    }
    if !current.isEmpty { tokens.append(current) }
    return tokens
  }

  /// Each run of the same letter once: "fuuuck" → "fuck".
  static func squeezed(_ s: String) -> String {
    var out = ""
    for ch in s where ch != out.last { out.append(ch) }
    return out
  }

  private typealias Run = (letter: Character, count: Int)

  private static func runs(_ s: String) -> [Run] {
    var out: [Run] = []
    for ch in s {
      if let last = out.last, last.letter == ch {
        out[out.count - 1].count += 1
      } else {
        out.append((ch, 1))
      }
    }
    return out
  }

  private static let stemRuns: [[Run]] = stems.map(runs)

  /// Whether [stem] appears in [name], a letter of it repeated any number of
  /// times ("fuuuck" has "fuck", "nigeria" hasn't "nigger": it needs two g's).
  private static func contains(_ name: [Run], _ stem: [Run]) -> Bool {
    guard !stem.isEmpty, stem.count <= name.count else { return false }
    for start in 0...(name.count - stem.count) {
      var ok = true
      for (i, run) in stem.enumerated() {
        let n = name[start + i]
        if n.letter != run.letter || n.count < run.count {
          ok = false
          break
        }
      }
      if ok { return true }
    }
    return false
  }
}
