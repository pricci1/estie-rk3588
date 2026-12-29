"""Generate a disposable EPUB and matching speech in the supplied directory."""
import subprocess
import sys
from pathlib import Path
from zipfile import ZipFile

out = Path(sys.argv[1])
text = '''We left the station early in the morning and walked down to the old bridge.
The river was running high after a week of rain in the mountains.
On the far bank a fisherman was pulling a green boat onto the shore.
He waved his hat and pointed to a narrow trail through the woods.
We followed the path until we reached a clearing full of yellow flowers.
There was a small stone house with a blue door and a broken window.
A brown dog slept in the shade beneath a row of apple trees.
My sister took a folded map from her pocket and spread it on the grass.
The lighthouse was still several miles away beyond the next hill.
We stopped for lunch and shared the last of our bread and cheese.
By the time we set off again the clouds had begun to lift.
Near the top of the hill we heard the distant cry of a sea bird.
The whole coast came into view as we rounded the final bend.
Below us wooden steps led down to a long white beach.
Two children were building a castle in the sand beside the water.
Their father was trying to fly a bright red kite in the afternoon breeze.
We took off our shoes and walked along the edge of the waves.
At sunset the lamp in the tower began to shine across the bay.
We found a quiet place to sit and watched the fishing boats return.
That night we caught the last train home and fell asleep before the first stop.'''
with ZipFile(out / 'Coast.epub', 'w') as book:
    book.writestr('mimetype', 'application/epub+zip')
    book.writestr('META-INF/container.xml', '''<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
    <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>''')
    book.writestr('book.opf', '''<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
    <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">urn:example:coast</dc:identifier>
    <dc:title>Coast</dc:title><dc:creator>Test Reader</dc:creator><dc:language>en</dc:language>
    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata>
    <manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
    <item id="story" href="story.xhtml" media-type="application/xhtml+xml"/></manifest>
    <spine><itemref idref="story"/></spine></package>''')
    head = '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en"><head><title>Coast</title></head><body>'
    book.writestr('nav.xhtml', head + '<nav epub:type="toc"><ol><li><a href="story.xhtml">Coast</a></li></ol></nav></body></html>')
    book.writestr('story.xhtml', head + ''.join(f'<p>{s}</p>' for s in text.splitlines()) + '</body></html>')
subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i',
                f"flite=text='{text}':voice=slt", '-c:a', 'aac', '-ar', '24000',
                '-metadata', 'title=Coast', str(out / 'Coast.m4b')], check=True)
