# Tag data sources (researched 2026-12-25)

## Collected
- `tags.json`: 23,000 tags (general 15,000 / character 3,000 / copyright 3,000 / artist 1,000 / meta 1,000), sorted by Danbooru post_count desc within category plan.
- Japanese from CC0 pairs: 17,890 / 23,000. Rest: own component-word translation fallback (marked `ja_source`).
- `description_ja`: own template explanation (marked `description_source`), not official definition. Verification all `unverified` (Full/Curated separate fields).
- Related/similar: computed by shared name tokens, not Danbooru related_tag API.

## Danbooru API
- Endpoint used: `GET https://danbooru.donmai.us/tags.json?limit=1000&page=N&search[category]=C&search[order]=count&search[is_deprecated]=false`
- Categories: 0 general, 1 artist, 3 copyright, 4 character, 5 meta. Fields: id, name, post_count, category, created_at, updated_at, is_deprecated, words.
- Terms/rate: help:api — global read limit 10 req/s, long sessions ~1 req/s, unique User-Agent, badly-behaved bots banned. Collector used ~1.1s interval + unique UA. No explicit data license found; tag names/counts are factual metadata, wiki text NOT copied.
- Update path for app: same endpoint paginated; aliases `tag_aliases.json`, implications `tag_implications.json`, related `related_tag.json` (not bulk-collected).

## tags.latent.moe (Latent Tags)
- Methodology page: 932,764 tags, updated Dec 20 2026; canonical names/categories/aliases/implications/wiki groups from Danbooru, offline ETL snapshot, no API fetch during visit.
- Attribution listed: Danbooru; deepghs/site_tags (CC BY 4.0 bulk seed); ffdkj Chinese table (no license declared); p1atdev ja pairs (CC0 1.0); dataproc5 monthly counts (no license declared).
- No public bulk-download/API or reuse license for Latent Tags itself found on methodology page, so it was used as provenance reference only, not scraped.

## Japanese translations
- p1atdev/danbooru-ja-tag-pair-20241015 (Hugging Face): 151,431 rows, CC0-1.0, title + other_names (mostly Pixiv Japanese tags, filtered). 144,704 rows had Japanese names usable here.
- Caveat: other_names are alias-style names, not always literal translations; quality varies.

## Collector
- `collect_tags.py` (needs pyarrow for parquet; note pandas/numpy conflict workaround in merge step).
