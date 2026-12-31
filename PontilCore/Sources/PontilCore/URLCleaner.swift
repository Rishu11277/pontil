import Foundation

/// Removes tracking parameters before a link is copied or shared.
public enum URLCleaner {
    private static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
        "igsh", "igshid", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "oly_anon_id", "oly_enc_id",
        "s_cid", "ref_src", "ref_url", "wickedid", "_openstat", "epik", "srsltid", "ss_email_id", "bsft_clkid",
    ]
    private static let prefixes = ["utm_", "hsa_", "mtm_", "pk_"]

    public static func clean(_ url: URL) -> URL {
        guard url.isWeb, var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let items = components.percentEncodedQueryItems
        else { return url }
        let isYouTube = ["youtu.be", "youtube.com", "music.youtube.com"].contains(url.displayHost)
        let kept = items.filter { item in
            let name = item.name.lowercased()
            if isYouTube, name == "si" { return false }
            return !names.contains(name) && !prefixes.contains { name.hasPrefix($0) }
        }
        guard kept.count < items.count else { return url }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url ?? url
    }
}
