import Foundation

/// One model in the catalogue and the quantizations Enigma ships for it. The
/// shared facts are stated once; each package adds its exact file, size,
/// SHA-256 and largest tensor (read from its GGUF header).
struct LocalModelFamily: Sendable {
  struct Package: Sendable {
    let id: String, quantization: String, file: String
    let byteCount: Int64, sha256: String, largestTensorBytes: Int64
  }

  let name: String
  let publisher: String
  let license: String
  let profile: LocalMultimodalProfile
  let qualityScore: Double
  /// F27: may change files and send messages, each after a card or with Undo. On for every model
  /// that was measured doing it (owner, 2026-12-22); the 4B-and-under families that left never were.
  let allowsSensitiveTools: Bool
  let summary: String
  /// "owner/name" on Hugging Face; weights and projector always share it and the revision.
  let repository: String
  let revision: String
  let projectorFile: String
  let projectorByteCount: Int64
  let projectorSHA256: String
  let supportsAudio: Bool
  /// The GGUF header's `<arch>.context_length`, the same for every package of the family (F35).
  let trainedContextLength: Int
  let packages: [Package]

  var parameters: Double { profile.parameters }
  var activeParameters: Double { profile.activeParameters }

  func url(_ file: String) -> URL {
    URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file)")!
  }

  var descriptors: [LocalModelDescriptor] {
    let projector = VerifiedModelArtifact(url: url(projectorFile), expectedByteCount: projectorByteCount,
                                          checksumSHA256: projectorSHA256)
    return packages.map { package in
      let memory = profile.memory(weights: package.byteCount, projector: projectorByteCount, context: 8192)
      return LocalModelDescriptor(id: package.id, displayName: name, downloadURL: url(package.file),
        expectedByteCount: package.byteCount, license: license, checksumSHA256: package.sha256,
        revision: revision, quantization: package.quantization, architecture: profile.architecture,
        chatTemplate: profile.chatTemplate, minimumLlamaBuild: LocalVisionRuntime.build,
        estimatedRuntimeMemory: memory, largestTensorBytes: package.largestTensorBytes,
        recommendedContextSize: 8192, qualityScore: qualityScore,
        performanceClass: supportsAudio ? "Vision + Audio model · Text and images in Enigma" : "Vision",
        parameterBillions: parameters, minimumMemory: memory, recommendedMemory: memory, projector: projector,
        runtimeBuild: LocalVisionRuntime.build, publisher: publisher, modelSummary: summary,
        inferenceProfile: profile, advertisedMemoryRange: nil, modelSupportsAudio: supportsAudio,
        activeParameterBillions: activeParameters, trainedContextLength: trainedContextLength,
        allowsSensitiveTools: allowsSensitiveTools)
    }
  }
}

// Catalogue reviewed 2026-12-22 — see docs/Updating-the-Model-Catalogue.md.
// Sizes and SHA-256 come from the Hugging Face tree API at each revision.
enum BundledLocalModels {
  static let families: [LocalModelFamily] = [
    // PrismML's ternary Bonsai packs, the only models offered (owner, 2026-12-22): the best one that
    // leaves comfortable room for other apps is Recommended. Each score is its base model's Artificial Analysis
    // score (Qwen3.5 4B 13, Qwen3.5 9B 13.5, Qwen3.8 27B 28) times PrismML's measured vision
    // retention against that base in BF16, because images are what local models mostly answer.
    // Vendor figures, not an Artificial Analysis listing. PTQ1_0 is PrismML's smallest packing of the
    // same weights. The IDs keep the q2_0 of the larger packing on purpose: whoever has that one is
    // offered this as its update, which takes its place.
    LocalModelFamily(name: "Bonsai 2 4B", publisher: "PrismML", license: "Apache-2.0", profile: .bonsai2_4B,
      // PrismML "Ternary Bonsai 2 2B/4B/9B" whitepaper, October 2026, Tables 6–7: vision
      // retention 91.3% (overall 94.6%; MMMU-Pro 64.86 against 68.09). 13 × 0.913.
      qualityScore: 11.9,
      allowsSensitiveTools: true,
      summary: "A ternary build of Qwen3.5 4B, small and fast for quick questions and screenshots.",
      repository: "prism-ml/Ternary-Bonsai-2-4B-gguf", revision: "8d6557168168f91ea6697a4a49ed2ef622b53adb",
      projectorFile: "Ternary-Bonsai-2-4B-mmproj-Q8_0.gguf", projectorByteCount: 366894624,
      projectorSHA256: "db939d5f9b7014137810205e91d05e5f54afd72b0b3af9d33bd7d82f7906a55d", supportsAudio: false,
      trainedContextLength: 262144,
      packages: [
        .init(id: "bonsai-2-4b-q2_0", quantization: "PTQ1_0", file: "Ternary-Bonsai-2-4B-PTQ1_0.gguf",
              byteCount: 949549920, sha256: "56711263ec9a9ffeaa74a3a0e58dece8127cf9268404746c721113ca76994d60",
              largestTensorBytes: 139059200),
      ]),
    LocalModelFamily(name: "Bonsai 2 9B", publisher: "PrismML", license: "Apache-2.0", profile: .bonsai2_9B,
      // PrismML "Ternary Bonsai 2 2B/4B/9B" whitepaper, October 2026, Tables 6–7: vision
      // retention 92.5% (overall 95.1%; MMMU-Pro 68.73 against 72.43). 13.5 × 0.925.
      qualityScore: 12.5,
      allowsSensitiveTools: true,
      summary: "A ternary build of Qwen3.5 9B, for detailed reasoning and documents in a small download.",
      repository: "prism-ml/Ternary-Bonsai-2-9B-gguf", revision: "5b2abb02362efbed46bbe204014b02837778b2c2",
      projectorFile: "Ternary-Bonsai-2-9B-mmproj-Q8_0.gguf", projectorByteCount: 624229664,
      projectorSHA256: "e0cb6f6988cea323ef798cd77d019bbb819af75582f034eaab0e7232314953db", supportsAudio: false,
      trainedContextLength: 262144,
      packages: [
        .init(id: "bonsai-2-9b-q2_0", quantization: "PTQ1_0", file: "Ternary-Bonsai-2-9B-PTQ1_0.gguf",
              byteCount: 1997486976, sha256: "3561df7ac7d26a71ffa991ac2db740b10841c3a350aa2676ccd3ff5d428b4e8b",
              largestTensorBytes: 222494720),
      ]),
    LocalModelFamily(name: "Bonsai 2.5 27B", publisher: "PrismML", license: "Apache-2.0", profile: .bonsai2_27B,
      // Ternary-Bonsai-2.5-27B-GGUF model card, November 2026: vision retention 97.2% (83.66
      // against 86.07; MMMU-Pro 77.6 against 81.7; tool calling 77.2 against 77.7, and 67.0 for
      // Bonsai 2 27B). 28 × 0.972.
      qualityScore: 27.2,
      allowsSensitiveTools: true,
      summary: "A ternary build of Qwen3.8 27B that brings the strongest reasoning to Macs with memory to spare.",
      repository: "prism-ml/Ternary-Bonsai-2.5-27B-GGUF", revision: "28a7093cc25bc151cc2b284c5570f12ce343fdcf",
      projectorFile: "Ternary-Bonsai-2.5-27B-mmproj-Q8_0.gguf", projectorByteCount: 629246976,
      projectorSHA256: "6807ede61d570bb86ba34b756a0fa109edc33668604de867c6ea6d8f1d631903", supportsAudio: false,
      trainedContextLength: 262144,
      packages: [
        // Bonsai 2 27B's ID: this is its update too, with the same projector.
        .init(id: "bonsai-2-27b-q2_0", quantization: "PTQ1_0", file: "Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
              byteCount: 5993834848, sha256: "929560ec9d37cf3cadd4b00cc87b51c570082a628dd830b4692dc0b2ed18dbbe",
              largestTensorBytes: 278118400),
      ]),
  ]

  static let models: [LocalModelDescriptor] = families.flatMap(\.descriptors)

  /// What an installed package that left the catalogue on 2026-12-22 left with, for installs saved
  /// before their record said so itself (F27, F35). Only the exact packages Enigma offered: an ID
  /// is the family's start and its quantization. The Bonsai entries are the larger `Q2_0` files.
  static func retired(_ model: LocalModelDescriptor) -> (allowsSensitiveTools: Bool, trainedContextLength: Int)? {
    let start = retiredFamilies.first { model.id == $0.key + model.quantization.lowercased() }
    return start?.value
  }

  private static let retiredFamilies: [String: (allowsSensitiveTools: Bool, trainedContextLength: Int)] = [
    "qwen3.5-2b-": (false, 262_144), "qwen3.5-4b-": (false, 262_144), "gemma-4-e4b-": (false, 131_072),
    "ministral-3-8b-": (true, 262_144), "qwen3.5-9b-": (true, 262_144), "gemma-4-12b-": (true, 262_144),
    "ministral-3-14b-": (true, 262_144), "gemma-4-26b-a4b-": (true, 262_144), "gemma-4-31b-": (true, 262_144),
    "qwen3.6-35b-a3b-": (true, 262_144), "qwen3.8-27b-": (true, 262_144),
    "bonsai-2-4b-": (true, 262_144), "bonsai-2-9b-": (true, 262_144), "bonsai-2-27b-": (true, 262_144),
  ]
}
