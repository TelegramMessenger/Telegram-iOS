from pathlib import Path
import re

here = Path(__file__).resolve().parent
root = here.parent
modules = root.parent
support = modules / "PostboxRust/TestSupport"
out = root / ".build/Core"
adapter = out / "adapter"
adapter.mkdir(parents=True, exist_ok=True)

def write(name, text):
    path = adapter / name
    if not path.exists() or path.read_text() != text:
        path.write_text(text)

def function(path, name):
    matches = re.findall(r"^(?:private )?func " + name + r"\b.*?^}", path.read_text(), re.M | re.S)
    result, = matches
    return result + "\n"

def replace(text, before, after):
    if text.count(before) != 1:
        raise ValueError(before)
    return text.replace(before, after)

manifest = (support / "Package.swift").read_text().replace("../../Postbox","../../../Postbox").replace("../../SSignalKit","../../../SSignalKit")
manifest = replace(manifest, '.package(path: "../../../SSignalKit")', '.package(path: "../../../SSignalKit"), .package(path: "../../../TelegramCore")')
manifest = replace(manifest, '.product(name: "Postbox",', '.product(name: "TelegramCore", package: "TelegramCore"), .product(name: "Postbox",')
(out / "Package.swift").write_text(manifest)

index = (support / "adapter/Index.swift").read_text().split("func indexProbe(")[0]
index = replace(index, "peer: PeerId = PeerId(namespace: indexNamespace, id: ._internalFromInt64Value(17))", "peer: PeerId, db: Postbox, reset: inout ProvedResetChats?, versions: inout [MessageId: UInt32]")
index = replace(index, "private let indexSeed", "let indexSeed")
index = replace(index, "private func indexMove", "func indexMove")
index = replace(index, "messageHistoryAnchoredNamespaces: [indexNamespace: [0]]", "messageHistoryAnchoredNamespaces: [indexNamespace: [0], Namespaces.Peer.CloudChannel: [0]]")
index = replace(index, "messageHoles: [indexNamespace:", "messageHoles: [Namespaces.Peer.CloudChannel: [0: [MessageTags(rawValue: 2), MessageTags(rawValue: 4)]], indexNamespace:")
index = replace(index, '    default: fatalError("unknown index move")', (here/"adapter/commands.swift").read_text() + '    default: fatalError("unknown index move")')
write("Fixture.swift", "@testable import TelegramCore\n" + index + function(support / "adapter/main.swift", "first"))
write("main.swift", (here / "adapter/main.swift").read_text())
