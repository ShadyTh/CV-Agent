#!/usr/bin/env python3
"""Add a page header with the given text to a .docx file (standard library only).

Used by generate-sample-cvs.sh so one sample CV keeps its contact details in a Word header part
(word/header1.xml) - a common real-world layout that a body-only DOCX parser would miss.

Usage: add_docx_header.py <input.docx> <output.docx> "<header text>"
"""
import re
import sys
import zipfile
from xml.sax.saxutils import escape

HEADER_PART = "word/header1.xml"
HEADER_REL_ID = "rIdCvHeader1"
HEADER_CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"
HEADER_REL_TYPE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header"
W_NS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
R_NS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def header_xml(text: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        f'<w:hdr xmlns:w="{W_NS}" xmlns:r="{R_NS}">'
        f'<w:p><w:r><w:t xml:space="preserve">{escape(text)}</w:t></w:r></w:p>'
        "</w:hdr>"
    )


def add_header(src: str, dst: str, text: str) -> None:
    with zipfile.ZipFile(src) as zin:
        parts = {name: zin.read(name) for name in zin.namelist()}

    content_types = parts["[Content_Types].xml"].decode("utf-8")
    content_types = content_types.replace(
        "</Types>",
        f'<Override PartName="/{HEADER_PART}" ContentType="{HEADER_CONTENT_TYPE}"/></Types>',
    )

    rels_name = "word/_rels/document.xml.rels"
    rels = parts[rels_name].decode("utf-8").replace(
        "</Relationships>",
        f'<Relationship Id="{HEADER_REL_ID}" Type="{HEADER_REL_TYPE}" Target="header1.xml"/></Relationships>',
    )

    document = parts["word/document.xml"].decode("utf-8")
    if 'xmlns:r="' not in document:
        document = document.replace("<w:document ", f'<w:document xmlns:r="{R_NS}" ', 1)
    reference = f'<w:headerReference w:type="default" r:id="{HEADER_REL_ID}"/>'
    if re.search(r"<w:sectPr\b[^>]*/>", document):
        document = re.sub(r"<w:sectPr\b([^>]*)/>", rf"<w:sectPr\1>{reference}</w:sectPr>", document, count=1)
    elif re.search(r"<w:sectPr\b[^>]*>", document):
        document = re.sub(r"(<w:sectPr\b[^>]*>)", rf"\1{reference}", document, count=1)
    else:
        document = document.replace("</w:body>", f"<w:sectPr>{reference}</w:sectPr></w:body>", 1)

    parts["[Content_Types].xml"] = content_types.encode("utf-8")
    parts[rels_name] = rels.encode("utf-8")
    parts["word/document.xml"] = document.encode("utf-8")
    parts[HEADER_PART] = header_xml(text).encode("utf-8")

    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zout:
        # [Content_Types].xml must be the first entry of an OOXML package.
        zout.writestr("[Content_Types].xml", parts.pop("[Content_Types].xml"))
        for name, data in parts.items():
            zout.writestr(name, data)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    add_header(sys.argv[1], sys.argv[2], sys.argv[3])
