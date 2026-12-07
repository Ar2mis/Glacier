#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swift build -c release
CORE_BIN=$(swift build -c release --show-bin-path)
source scripts/swift_core_flags.sh
swiftc "${GLACIER_CORE_FLAGS[@]}" -swift-version 5 -O -parse-as-library Sources/SpeechCapture.swift Sources/SentenceFeed.swift Sources/GPTTranslator.swift Sources/CaptionHistory.swift Sources/ExportFolder.swift Sources/LectureArchive.swift Sources/WordExporter.swift Tests/ArchiveVerify.swift -o .build/verify-archive
.build/verify-archive

python3 - <<'PYQA'
from pathlib import Path
from zipfile import ZipFile
from xml.etree import ElementTree as ET
path = Path('.build/archive-output-path.txt').read_text()
with ZipFile(path) as archive:
    assert archive.testzip() is None, 'Corrupt DOCX ZIP member'
    root = ET.fromstring(archive.read('word/document.xml'))
    ns = {'w': 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'}
    elements = root.findall('.//w:p', ns)
    paragraphs = [''.join(n.text or '' for n in p.findall('.//w:t', ns)) for p in elements]
    text = '\n'.join(paragraphs)
    expected = ['中文课堂总结', '思维导图', 'Key Knowledge Outline', '完整英文转录', '完整中文翻译']
    positions = [paragraphs.index(title) for title in expected]
    assert positions == sorted(positions), 'Study notes and full transcript sections out of order'
    for offset, index in enumerate(positions):
        properties = elements[index].find('w:pPr', ns)
        assert properties.find('w:pStyle', ns).get('{%s}val' % ns['w']) == 'Heading1'
        assert (properties.find('w:pageBreakBefore', ns) is not None) == (offset >= 3)
    styles = ET.fromstring(archive.read('word/styles.xml'))
    for level in (1, 2):
        style = next(s for s in styles if s.get('{%s}styleId' % ns['w']) == 'Heading%d' % level)
        assert style.find('w:pPr/w:keepNext', ns) is not None
        assert style.find('w:pPr/w:keepLines', ns) is not None
        assert style.find('w:pPr/w:outlineLvl', ns).get('{%s}val' % ns['w']) == str(level - 1)
    drawing = {'wp': 'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing'}
    image = root.find('.//wp:docPr', drawing)
    assert image.get('title') == '课堂思维导图' and '随机分配' in image.get('descr', '')
    extent = root.find('.//wp:extent', drawing)
    assert 0 < int(extent.get('cx')) <= 5_700_000 and 0 < int(extent.get('cy')) <= 6_000_000
    assert 'WhisperKit' in text and '来源 Wispr Note' not in text
    english = '\n'.join(paragraphs[positions[-2]:positions[-1]])
    assert all('Example %s.' % n in english for n in range(1, 23)), 'English source paragraphs missing'
    assert archive.read('word/media/mindmap.png').startswith(b'\x89PNG\r\n\x1a\n')
with ZipFile(Path('.build/offline-archive-output-path.txt').read_text()) as archive:
    assert archive.testzip() is None
    root = ET.fromstring(archive.read('word/document.xml'))
    text = '\n'.join(n.text or '' for n in root.findall('.//w:t', ns))
    assert all('Example %s.' % n in text for n in range(1, 23))
    assert 'No AI summary or Chinese translation' in text
print('PASS: independent offline Word reader confirms complete English and honest section labeling')
print('PASS: independent DOCX reader validates CRC, Unicode, complete English-before-Chinese ordering and mind map')
print('PASS: Word headings, pagination, map extent and accessible image label')
PYQA
