# bnakapwn

Bnakaran is a small apartment-listings board. Browse flats across Yerevan,
filter by district, price and features, or post your own.

```
http://<host>:<port>/     the rentals board
```

The listing engine was vibe-coded in a weekend — our engineers swapped the
boring built-in body parser for an in-house one they swear is faster. Some
people say LLMs can leave security holes, but we used frontier models, so...
who cares?

The flag is a file on the server. You'll need to run something there to read it.
There is **no separate download** — everything the box was deployed with is
already reachable from the box. Look around.

*pwn (native) · hard · flag format `CYHUB{...}`*
