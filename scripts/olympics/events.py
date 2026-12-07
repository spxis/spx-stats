"""The Olympic events this loader knows and the Games each was held at. Titles are the English Wikipedia articles' (redirects are followed by the API)."""

# Summer Games 1896-2024 (1906 Intercalated Games are not IOC Games and are left out; 1916, 1940 and 1944 were not held).
GAMES = [1896, 1900, 1904, 1908, 1912, 1920, 1924, 1928, 1932, 1936, 1948, 1952, 1956, 1960, 1964, 1968, 1972, 1976, 1980, 1984, 1988, 1992,
         1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024]

EVENTS = {
    "100m-m": {"title": "Athletics at the {y} Summer Olympics – Men's 100 metres", "years": GAMES},
    "100m-w": {"title": "Athletics at the {y} Summer Olympics – Women's 100 metres", "years": [y for y in GAMES if y >= 1928]},
    # Swimming: no 100 m freestyle at 1900 (200 m) or 1904 (100 yards); women swam from 1912. The 2024 articles are titled "100-metre" and the API follows the redirect.
    "100free-m": {"title": "Swimming at the {y} Summer Olympics – Men's 100 metre freestyle", "years": [y for y in GAMES if y not in (1900, 1904)]},
    "100free-w": {"title": "Swimming at the {y} Summer Olympics – Women's 100 metre freestyle", "years": [y for y in GAMES if y >= 1912]},
}

# The other freestyle distances, in the Games each article exists for on English Wikipedia (the 1904 yard races, the 1896 500 m and 1200 m and the 1900 swims
# other than the 200 m have other titles and are left out; the 1906 Games are left out as everywhere).
FREESTYLE = {
    "50free-m": [1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "50free-w": [1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "200free-m": [1900, 1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "200free-w": [1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "400free-m": [1908, 1912, 1920, 1924, 1928, 1932, 1936, 1948, 1952, 1956, 1960, 1964, 1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "400free-w": [1924, 1928, 1932, 1936, 1948, 1952, 1956, 1960, 1964, 1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "800free-m": [2020, 2024],
    "800free-w": [1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "1500free-m": [1908, 1912, 1920, 1924, 1928, 1932, 1936, 1948, 1952, 1956, 1960, 1964, 1968, 1972, 1976, 1980, 1984, 1988, 1992, 1996, 2000, 2004, 2008, 2012, 2016, 2020, 2024],
    "1500free-w": [2020, 2024],
}
for _k, _years in FREESTYLE.items():
    _d, _g = _k.split("free-")
    EVENTS[_k] = {"title": "Swimming at the {y} Summer Olympics – " + ("Men's" if _g == "m" else "Women's") + " " + _d + " metre freestyle", "years": _years}

STROKES = {
    "back": ("backstroke", {
        "100-m": [y for y in GAMES if y >= 1908 and y != 1964],
        "100-w": [y for y in GAMES if y >= 1924],
        "200-m": [1900] + [y for y in GAMES if y >= 1964],
        "200-w": [y for y in GAMES if y >= 1968],
        "100yd-m": [1904],
    }),
    "breast": ("breaststroke", {
        "200-m": [y for y in GAMES if y >= 1908],
        "200-w": [y for y in GAMES if y >= 1924],
        "400-m": [1912, 1920],
        "100-m": [y for y in GAMES if y >= 1968],
        "100-w": [y for y in GAMES if y >= 1968],
        "440yd-m": [1904],
    }),
    "fly": ("butterfly", {
        "100-m": [y for y in GAMES if y >= 1968],
        "100-w": [y for y in GAMES if y >= 1956],
        "200-m": [y for y in GAMES if y >= 1956],
        "200-w": [y for y in GAMES if y >= 1968],
    }),
    "im": ("individual medley", {
        "200-m": [1968, 1972] + [y for y in GAMES if y >= 1984],
        "200-w": [1968, 1972] + [y for y in GAMES if y >= 1984],
        "400-m": [y for y in GAMES if y >= 1964],
        "400-w": [y for y in GAMES if y >= 1964],
    }),
}
for _stroke, (_label, _events) in STROKES.items():
    for _event, _years in _events.items():
        _d, _g = _event.split("-")
        _measure = _d.removesuffix("yd") + " yard" if _d.endswith("yd") else _d + " metre"
        _division = "Men's" if _g == "m" else "Women's"
        EVENTS[f"{_d}{_stroke}-{_g}"] = {
            "title": "Swimming at the {y} Summer Olympics – " + f"{_division} {_measure} {_label}",
            "years": _years,
        }

SWIM_RELAYS = {
    "4x50ydfree-m": [1904],
    "4x100free-m": [1964, 1968, 1972] + [y for y in GAMES if y >= 1984],
    "4x100free-w": [y for y in GAMES if y >= 1912],
    "4x200free-m": [y for y in GAMES if y >= 1908],
    "4x200free-w": [y for y in GAMES if y >= 1996],
    "4x100medley-m": [y for y in GAMES if y >= 1960],
    "4x100medley-w": [y for y in GAMES if y >= 1960],
    "4x100medley-x": [2020, 2024],
}
for _event, _years in SWIM_RELAYS.items():
    _d, _g = _event.split("-")
    _length = _d.split("x")[1]
    _stroke = "freestyle" if "free" in _length else "medley"
    _measure = "50 yard" if _length.startswith("50yd") else _length[:3] + " metre"
    _division = {"m": "Men's", "w": "Women's", "x": "Mixed"}[_g]
    EVENTS[_event] = {
        "title": "Swimming at the {y} Summer Olympics – " + f"{_division} 4 × {_measure} {_stroke} relay",
        "years": _years,
    }

TRACK = {
    "200m": ("200 metres", 1900, 1948),
    "400m": ("400 metres", 1896, 1964),
    "110h": ("110 metres hurdles", 1896, None),
    "100h": ("100 metres hurdles", None, 1972),
    "400h": ("400 metres hurdles", [1900, 1904, 1908] + [y for y in GAMES if y >= 1920], 1984),
    "800m": ("800 metres", 1896, [1928] + [y for y in GAMES if y >= 1960]),
    "1500m": ("1500 metres", 1896, 1972),
    "3000st": ("3000 metres steeplechase", 1920, 2008),
    "5000m": ("5000 metres", 1912, 1996),
    "10000m": ("10,000 metres", 1912, 1988),
    "4x100m": ("4 × 100 metres relay", 1912, 1928),
    "4x400m": ("4 × 400 metres relay", 1912, 1972),
}
for _event, (_label, _men, _women) in TRACK.items():
    for _g, _division, _years in (("m", "Men's", _men), ("w", "Women's", _women)):
        if _years is not None:
            EVENTS[f"{_event}-{_g}"] = {
                "title": "Athletics at the {y} Summer Olympics – " + f"{_division} {_label}",
                "years": [y for y in GAMES if y >= _years] if isinstance(_years, int) else _years,
            }
EVENTS["4x400m-x"] = {
    "title": "Athletics at the {y} Summer Olympics – Mixed 4 × 400 metres relay",
    "years": [2020, 2024],
}


def titles(keys):
    out = []
    for k, e in EVENTS.items():
        if keys and k not in keys: continue
        out += [(k, y, e["title"].format(y=y)) for y in e["years"]]
    return out
