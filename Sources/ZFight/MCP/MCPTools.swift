import Foundation

/// The tools ZFight offers over MCP, as JSON Schema.
enum MCPTools {
    private static let input: [String: Any] = [
        "type": "string", "description": "Absolute path of the image (PNG, JPEG, HEIC, TIFF, WebP…).",
    ]

    private static func output(_ what: String) -> [String: Any] {
        ["type": "string", "description": "Where to write the \(what): a file path, or a folder (ending in /). Defaults to the image’s folder, named like “photo_\(what == "matte" ? "matte" : what == "depth map" ? "depth" : "cutout").png”. Existing files are never overwritten; a number is added instead."]
    }

    private static func quality(_ levels: [Quality], _ extra: String) -> [String: Any] {
        ["type": "string", "enum": levels.map(\.rawValue),
         "description": "Model quality. Defaults to the user’s default from ZFight’s settings. \(extra) Levels whose model isn’t installed fail until the user agrees to install it (see install_model)."]
    }

    private static let readOnly: [String: Any] = ["readOnlyHint": true, "openWorldHint": false]
    private static let writesFiles: [String: Any] = ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false]

    static let definitions: [[String: Any]] = [
        [
            "name": "list_models",
            "title": "List models",
            "description": "Lists ZFight’s background-removal and depth models with quality level, download size, licence and whether each is installed. Call this to see what works without a download.",
            "inputSchema": ["type": "object", "properties": [String: Any](), "additionalProperties": false],
            "annotations": readOnly,
        ],
        [
            "name": "remove_background",
            "title": "Remove background",
            "description": "Removes the background from an image and writes a transparent PNG cutout at full resolution, optionally with its greyscale matte. Runs locally. Quality “builtIn” (Apple Vision) never needs a download.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "input": input,
                    "output": output("cutout"),
                    "quality": quality(Quality.cutoutLevels, "“builtIn” is Apple Vision and needs no download."),
                    "edge": ["type": "string", "enum": EdgeMode.allCases.map(\.rawValue), "description": "“soft” keeps a soft matte (hair, fur); “hard” cuts at the threshold. Default soft."],
                    "feather": ["type": "number", "minimum": 0, "maximum": 50, "description": "Edge softening in pixels. Default 0."],
                    "grow": ["type": "number", "minimum": -50, "maximum": 50, "description": "Grow (+) or shrink (−) the mask, in pixels. Default 0."],
                    "threshold": ["type": "number", "minimum": 0, "maximum": 1, "description": "Cut-off for the hard edge. Default 0.5."],
                    "matte": ["type": "boolean", "description": "Also write the greyscale matte (alpha) as a PNG."],
                    "matte_output": output("matte"),
                ],
                "required": ["input"],
                "additionalProperties": false,
            ],
            "annotations": writesFiles,
        ],
        [
            "name": "generate_depth_map",
            "title": "Generate depth map",
            "description": "Estimates depth for an image and writes a depth map at full resolution: 16-bit greyscale by default (white = near), or a colour-mapped 8-bit PNG. Runs locally. Every depth quality needs a downloaded model; list_models shows which are installed.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "input": input,
                    "output": output("depth map"),
                    "quality": quality(Quality.depthLevels, ""),
                    "format": ["type": "string", "enum": DepthExportFormat.allCases.map(\.rawValue), "description": "Greyscale file format. Defaults to the user’s setting (usually png16), or tiff16 when output ends in .tif/.tiff."],
                    "color_map": ["type": "string", "enum": DepthColorMap.allCases.map(\.rawValue), "description": "“gray” writes the depth values; “turbo” and “viridis” write a colour visualisation (8-bit PNG). Default gray."],
                    "invert": ["type": "boolean", "description": "Make far white and near black."],
                    "near": ["type": "number", "minimum": 0, "maximum": 1, "description": "Depth (1 = nearest) that maps to white. Default 1."],
                    "far": ["type": "number", "minimum": 0, "maximum": 1, "description": "Depth that maps to black. Default 0."],
                    "curve": ["type": "number", "minimum": -1, "maximum": 1, "description": "−1 spreads background detail, +1 spreads foreground detail. Default 0."],
                    "smoothing": ["type": "number", "minimum": 0, "maximum": 1, "description": "Edge-preserving smoothing. Default 0."],
                    "subject_only": ["type": "boolean", "description": "Keep depth only on the subject (runs background removal first)."],
                    "subject_background": ["type": "string", "enum": SubjectBackground.allCases.map(\.rawValue), "description": "With subject_only: what surrounds the subject. Default black."],
                    "subject_quality": quality(Quality.cutoutLevels, "With subject_only: the background-removal quality. Default “builtIn”, which needs no download."),
                ],
                "required": ["input"],
                "additionalProperties": false,
            ],
            "annotations": writesFiles,
        ],
        [
            "name": "install_model",
            "title": "Install model",
            "description": "Downloads, verifies and installs one model (often hundreds of MB, some over 1 GB, some non-commercial). NEVER call this without asking the user first in this conversation: tell them the model’s name, download size and licence from list_models, and call it only if they say yes. When the client supports it, ZFight also asks the user itself.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "model_id": ["type": "string", "description": "The model’s id from list_models."],
                    "user_confirmed": ["type": "boolean", "description": "true only if the user explicitly agreed to download this model in this conversation."],
                ],
                "required": ["model_id", "user_confirmed"],
                "additionalProperties": false,
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": true],
        ],
    ]
}
