"""Schreibt die trainierten Gewichte in den Quelltext: python3 embed.py gewichte.bin"""
import base64, pathlib, sys

data = base64.b64encode(pathlib.Path(sys.argv[1]).read_bytes()).decode()
lines = "\n".join("        " + data[i:i + 120] for i in range(0, len(data), 120))
target = pathlib.Path(__file__).parents[2] / "Sources/SmartRadioCore/SpeechNetWeights.swift"
target.write_text(f'''import Foundation

// Erzeugt von research/speech-model/embed.py, nicht von Hand ändern.
extension SpeechNet {{
    /// Das fertig trainierte Netz.
    static let standard = SpeechNet(packed: Data(base64Encoded: """
{lines}
        """, options: .ignoreUnknownCharacters)!)!
}}
''')
