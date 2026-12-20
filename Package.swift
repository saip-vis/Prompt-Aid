// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PromptAidCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "PromptAidCore", targets: ["PromptAidCore"])],
    targets: [
        .target(name: "PromptAidCore", path: "native", exclude: ["Theme.swift", "CouncilView.swift", "PromptAid.swift", "BuildMode.swift", "BuildMain.swift", "EditingMenu.swift", "BuildComparisonView.swift", "BuildResultsView.swift", "CheckLearningView.swift", "ChatContextView.swift", "ImprovementViews.swift", "build.sh", "Tests"], sources: ["ServiceClient.swift", "ReviewProtocol.swift", "BuildModels.swift", "BuildComparisonModels.swift", "BuildDraft.swift"]),
        .testTarget(name: "PromptAidCoreTests", dependencies: ["PromptAidCore"], path: "native/Tests")
    ]
)
