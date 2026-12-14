"""Translate the canonical C renderer's constant data for native compilation."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "fetch.c").read_text()
TOKEN = re.compile(r'"(?:[^"\\]|\\.)*"|\w+')
MODES = ("bedrock", "gentoo", "cachyos", "endeavouros")
FIELDS = "distro kernel uptime wm packages terminal memory shell cpu gpu".split()
ESCAPES = {"\\": "\\", '"': '"', "n": "\n", "033": "\x1b", "-": "-"}


def literal(value):
    return re.sub(r"\\(033|.)", lambda m: ESCAPES[m[1]], value[1:-1])


def templates():
    constants = {
        key: literal(value)
        for key, value in re.findall(r'^#define (RESET|BOLD|NORD\d+) ("[^"]+")', SOURCE, re.M)
    }
    output = {}
    for mode in MODES:
        body = SOURCE.split(f"static void print_{mode}_fetch(", 1)[1].split("\n}", 1)[0]
        lines = []
        fields = []
        for line in body.splitlines()[1:]:
            fmt, _, field = line.strip().removeprefix("OUT(").removesuffix(");").partition(", info->")
            prefix = "".join(literal(x) if x.startswith('"') else constants[x] for x in TOKEN.findall(fmt))
            if field:
                fields.append(field)
                assert prefix.count("%s") == 1
            lines.append(prefix.replace("%s", "\x00"))
        assert fields == FIELDS, (mode, fields)
        output[mode] = lines
    return output


def quoted(data, lang):
    def escape(byte):
        if byte == 34:
            return r'\"'
        if byte == 92:
            return r"\\"
        if byte == 10:
            return r"\n"
        if 32 <= byte < 127:
            return chr(byte)
        return f"\\{byte:03o}" if lang == "c" else f"\\x{byte:02x}"

    return '"' + "".join(map(escape, data.encode())) + '"'


def ada_literal(line):
    def item(chunk):
        if chunk in ("\0", "\x1b", "\n"):
            return f"Character'Val ({ord(chunk)})"
        return '"' + chunk.replace('"', '""') + '"'

    return " & ".join(item(chunk) for chunk in re.split(r"([\0\x1b\n])", line) if chunk)


def generate(lang):
    if lang == "ada":
        yield "package Artwork with SPARK_Mode is"
    for name, lines in templates().items():
        if lang == "rust":
            yield f"pub const {name.upper()}: &[u8] = b{quoted(''.join(lines), lang)};"
        elif lang in ("luma", "cx", "ante", "carp"):
            # A printable field separator keeps each template a valid C string.
            raw = "".join(lines)
            assert "~" not in raw
            raw = raw.replace("\x00", "~")
            encoded = raw.replace("\\", "\\\\").replace('"', '\\"').replace("\n", r"\n")
            if lang == "luma":
                if name == MODES[0]:
                    yield '@module "bfetch_art"'
                yield f'pub const {name}: *byte = "{encoded}";'
            elif lang == "cx":
                yield f'string art_{name}() {{ return "{encoded}"; }}'
            elif lang == "ante":
                yield f'art_{name} = "{encoded}"'
            else:
                yield f'(def art-{name} "{encoded}")'
        elif lang == "zig":
            yield f"pub const {name} ="
            yield " ++\n".join("    " + quoted(line, lang) for line in lines) + ";"
        elif lang == "c":
            yield f"static const char art_{name}[] ="
            yield "\n".join("    " + quoted(line, lang) for line in lines) + ";"
        elif lang == "milo":
            encoded = "".join(lines).replace("\\", "\\\\").replace('"', '\\"') \
                .replace("\n", r"\n").replace("\x00", r"\0").replace("\x1b", r"\x1b")
            yield f'pub fn {name}(): string {{ return "{encoded}" }}'
        elif lang == "inko":
            encoded = "".join(lines).replace("\\", "\\\\").replace("'", "\\'") \
                .replace("\n", r"\n").replace("\x00", r"\u{0}").replace("\x1b", r"\u{1b}")
            yield f"let pub {name.upper()} = '{encoded}'"
        elif lang == "ada":
            yield f"   {name.title()} : constant String :="
            yield " &\n".join("     " + ada_literal(line) for line in lines) + ";"
        else:
            raise ValueError(f"unsupported language {lang}")
    if lang == "ada":
        yield "end Artwork;"


if __name__ == "__main__":
    lang, destination = sys.argv[1:]
    Path(destination).write_text("\n".join(generate(lang)) + "\n")
