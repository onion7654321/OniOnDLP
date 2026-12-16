use crate::validate_url;
use regex::Regex;
use serde::Serialize;
use std::sync::LazyLock;
use url::Url;

#[derive(Serialize)]
pub struct Link {
    pub url: Url,
    pub original: String,
    pub source: &'static str,
    pub mode: &'static str,
    pub enabled: bool,
}

fn host_matches(host: &str, domain: &str) -> bool {
    host == domain
        || host
            .strip_suffix(domain)
            .is_some_and(|prefix| prefix.ends_with('.'))
}

fn source(host: &str) -> Option<(&'static str, bool)> {
    [
        (
            "YouTube",
            true,
            &["youtube.com", "youtu.be", "youtube-nocookie.com"][..],
        ),
        ("Vimeo", false, &["vimeo.com"]),
        (
            "Niconico",
            true,
            &["nicovideo.jp", "niconico.jp", "nico.ms"],
        ),
        ("X", true, &["x.com", "twitter.com"]),
        ("Facebook", true, &["facebook.com", "fb.watch", "fb.com"]),
        ("SoundCloud", true, &["soundcloud.com", "snd.sc"]),
        ("Spotify", false, &["spotify.com"]),
    ]
    .into_iter()
    .find(|(_, _, domains)| domains.iter().any(|domain| host_matches(host, domain)))
    .map(|(name, enabled, _)| (name, enabled))
}

pub fn classify(raw: &str) -> Result<Link, &'static str> {
    let mut url = validate_url(raw)?;
    if !url.username().is_empty() || url.password().is_some() {
        return Err("URLs with embedded credentials are unsupported.");
    }
    let host = url
        .host_str()
        .unwrap_or_default()
        .trim_end_matches('.')
        .to_owned();
    let (source, enabled) = source(&host).ok_or("Unsupported source.")?;
    let path = url.path().to_lowercase();
    let path = path.trim_end_matches('/');
    let first = |key: &str| {
        url.query_pairs()
            .find(|(name, value)| name == key && !value.is_empty())
            .map(|(_, value)| value.into_owned())
    };
    let mut query = Vec::new();
    let mut playlist = false;
    match source {
        "YouTube" => {
            let short = host_matches(&host, "youtu.be");
            if (short || matches!(path, "/watch" | "/playlist"))
                && let Some(list) = first("list")
            {
                query.push(("list", list));
                playlist = true;
                url = Url::parse("https://www.youtube.com/playlist").expect("fixed URL");
            } else if path == "/watch"
                && let Some(id) = first("v")
            {
                query.push(("v", id));
            }
            playlist |= path == "/playlist";
        }
        "SoundCloud" => {
            if let Some(token) = first("secret_token") {
                query.push(("secret_token", token));
            }
            playlist = host_matches(&host, "snd.sc")
                || host == "on.soundcloud.com"
                || path
                    .split('/')
                    .filter(|segment| !segment.is_empty())
                    .count()
                    == 1
                || [
                    "/sets/",
                    "/albums/",
                    "/likes",
                    "/reposts",
                    "/tracks",
                    "/popular-tracks",
                ]
                .iter()
                .any(|segment| path.contains(segment));
        }
        "Niconico" => {
            playlist = ["/mylist/", "/series/", "/user/", "/search/"]
                .iter()
                .any(|segment| path.contains(segment));
        }
        "Facebook" => {
            let keys: &[&str] = if matches!(path, "/story.php" | "/permalink.php") {
                &["story_fbid", "id"][..]
            } else if path == "/watch" || path.contains("video") {
                &["v"]
            } else {
                &[]
            };
            query.extend(
                keys.iter()
                    .filter_map(|key| first(key).map(|value| (*key, value))),
            );
        }
        "Vimeo" => {
            if let Some(key) = first("h") {
                query.push(("h", key));
            }
        }
        _ => {}
    }
    let mode = if playlist {
        "playlist"
    } else if path == "/live" || path.starts_with("/live/") || host == "live.nicovideo.jp" {
        "stream"
    } else {
        "video"
    };
    let _ = url.set_scheme("https");
    url.set_fragment(None);
    url.set_query(None);
    if !query.is_empty() {
        url.query_pairs_mut().extend_pairs(query);
    }
    Ok(Link {
        url,
        original: raw.to_owned(),
        source,
        mode,
        enabled,
    })
}

pub fn extract(text: &str) -> Vec<Link> {
    static LINKS: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r#"(?i)(?:https?://|www\.)[^\s<>"'`]+"#).expect("valid URL pattern")
    });
    static SEPARATOR: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?i)[,，]\s*(https?://|www\.)").expect("valid separator"));
    let text = text.replace("&amp;", "&");
    let text = SEPARATOR.replace_all(&text, " ${1}");
    static DELETED: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^[ \t]+\(deleted\)").expect("valid deletion marker"));
    LINKS
        .find_iter(&text)
        .filter_map(|hit| {
            if DELETED.is_match(&text[hit.end()..]) {
                return None;
            }
            let original = hit.as_str().trim_end_matches([
                '.', ',', ';', ':', '!', '?', ')', ']', '}', '。', '，', '\\',
            ]);
            let raw = if original
                .get(..4)
                .is_some_and(|prefix| prefix.eq_ignore_ascii_case("www."))
            {
                format!("https://{original}")
            } else {
                original.to_owned()
            };
            let mut link = classify(&raw).ok()?;
            link.original = original.to_owned();
            Some(link)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::extract;

    #[test]
    fn ignores_marked_links_and_keeps_the_original_spelling_for_display() {
        let link = "https://www.youtube.com/watch?v=abcdefghijk&t=30";
        let marked = format!("{link} (deleted)\n{link}");
        let results = extract(&marked);
        assert_eq!(results.len(), 1);
        assert_eq!(results[0].original, link);
        assert_eq!(
            results[0].url.as_str(),
            "https://www.youtube.com/watch?v=abcdefghijk"
        );
    }
}
