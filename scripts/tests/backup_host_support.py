"""Production declarations shared by the two Foundation-only snapshot test packages."""
import hashlib


def include_display_models(root, manifest, blocks):
    """Keep the production locale mapping without the app preference and widget stores."""
    path = root / "Sources/Shared/Helpers/AppLanguageAndTheme.swift"
    text = path.read_text()
    start = text.index("enum AppLanguage:")
    end = text.index("    static var current: AppLanguage", start)
    blocks.append(text[start:end] + "}\n")
    mask = text.index("enum AppPrivacyMask {")
    blocks.append(text[mask:text.index("    static var isEnabled:", mask)] + "}\n")
    manifest[str(path.relative_to(root))] = {
        "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(), "extracted": True,
    }


def include_archive_error(root, manifest, blocks):
    path = root / "Sources/Shared/Services/Backups/BackupArchiveTypes.swift"
    text = path.read_text()
    start = text.index("enum BackupArchiveError:")
    blocks.append(text[start:text.index("\n}", start) + 2])
    manifest[str(path.relative_to(root))] = {
        "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(), "extracted": True,
    }


def include_cad_models(root, manifest, blocks):
    """Use the same Codable fields while leaving platform views and GPU code out."""
    cad = root / "Sources/Shared/Views/CAD"

    def read(name):
        path = cad / name
        manifest[str(path.relative_to(root))] = {
            "source_sha256": hashlib.sha256(path.read_bytes()).hexdigest(), "extracted": True,
        }
        return path.read_text()

    workspace = read("AppCADWorkspace.swift")
    blocks.append(workspace[workspace.index("struct CADAnchor:"):workspace.index("extension AppCADDocumentView")])
    survey = read("AppCADSurvey.swift")
    blocks.append("import CryptoKit")
    blocks.append(survey[survey.index("struct CADSurvey:"):survey.index("    var floor: Double")] + "}\n")
    markup = read("AppCADMarkupModels.swift")
    for declaration, first_ui in [("enum CADMarkupTool:", "    var localizedTitle:"),
                                  ("enum CADMarkupColor:", "    var swiftUIColor:")]:
        blocks.append(markup[markup.index(declaration):markup.index(first_ui)] + "}\n")
    blocks.append(markup[markup.index("struct CADMarkupPoint:"):markup.index("struct CADMarkupEnvelope:")])
