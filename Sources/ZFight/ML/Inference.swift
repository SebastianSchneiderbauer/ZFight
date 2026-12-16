import Accelerate
import CoreImage
import CoreML
import Vision

enum InferenceError: LocalizedError {
    case badModel(String)
    case noSubject

    var errorDescription: String? {
        switch self {
        case .badModel(let detail): "The model gave an unexpected result (\(detail))."
        case .noSubject: "No subject was found in this image."
        }
    }
}

/// Runs models on an image and turns their output into working-size greyscale images:
/// a matte (1 = subject) or a normalised depth map (1 = nearest).
enum Inference {
    // MARK: Background removal

    static func cutout(model: MLModel, info: ModelInfo, image: LoadedImage) async throws -> CIImage {
        let provider = try inputProvider(model: model, info: info, image: image.cgImage)
        try Task.checkCancellation()
        let out = try await model.prediction(from: provider)
        try Task.checkCancellation()
        var (values, w, h) = try floats(out, name: info.outputName)
        // Some conversions return logits, others probabilities.
        var lo = Float(0), hi = Float(0)
        vDSP_minv(values, 1, &lo, vDSP_Length(values.count))
        vDSP_maxv(values, 1, &hi, vDSP_Length(values.count))
        if lo < -0.01 || hi > 1.01 {
            for i in values.indices { values[i] = 1 / (1 + exp(-values[i])) }
        }
        return Processing.upsample(Processing.grayImage(values, width: w, height: h), to: image.ciImage)
    }

    /// Apple's built-in subject lifting (no download). Returns a full-resolution soft mask.
    static func builtInCutout(image: LoadedImage) async throws -> CIImage {
        try await Task.detached(priority: .userInitiated) {
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image.cgImage, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()
            guard let obs = request.results?.first, !obs.allInstances.isEmpty else { throw InferenceError.noSubject }
            let buffer = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
            let (values, w, h) = try floats(buffer)
            let mask = Processing.grayImage(values, width: w, height: h)
            if w == image.cgImage.width && h == image.cgImage.height { return mask }
            return Processing.upsample(mask, to: image.ciImage)
        }.value
    }

    // MARK: Depth

    static func depth(model: MLModel, info: ModelInfo, image: LoadedImage) async throws -> CIImage {
        let provider = try inputProvider(model: model, info: info, image: image.cgImage)
        try Task.checkCancellation()
        let out = try await model.prediction(from: provider)
        try Task.checkCancellation()
        var (values, w, h) = try floats(out, name: info.outputName)
        if info.output == .depth {
            for i in values.indices { values[i] = 1 / max(values[i], 1e-4) }
        }
        normalize(&values)
        return Processing.upsample(Processing.grayImage(values, width: w, height: h), to: image.ciImage)
    }

    /// Maps the 0.5th…99.5th percentile onto 0…1, so a few outliers don't flatten the map.
    static func normalize(_ values: inout [Float]) {
        guard !values.isEmpty else { return }
        let stride = max(1, values.count / 200_000)
        var sample = Swift.stride(from: 0, to: values.count, by: stride).map { values[$0] }.filter { $0.isFinite }
        guard !sample.isEmpty else { return }
        sample.sort()
        let lo = sample[Int(Double(sample.count - 1) * 0.005)]
        let hi = sample[Int(Double(sample.count - 1) * 0.995)]
        let span = max(hi - lo, 1e-6)
        for i in values.indices {
            let v = values[i].isFinite ? values[i] : lo
            values[i] = min(max((v - lo) / span, 0), 1)
        }
    }

    // MARK: Input

    static func inputProvider(model: MLModel, info: ModelInfo, image: CGImage) throws -> MLFeatureProvider {
        guard let desc = model.modelDescription.inputDescriptionsByName[info.inputName] else {
            throw InferenceError.badModel("missing input \(info.inputName)")
        }
        let value: MLFeatureValue
        if let constraint = desc.imageConstraint {
            value = try MLFeatureValue(cgImage: image, constraint: constraint, options: [
                .cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue,
            ])
        } else if let constraint = desc.multiArrayConstraint {
            value = MLFeatureValue(multiArray: try tensor(image, constraint: constraint, imagenet: info.normalization == .imagenet))
        } else {
            throw InferenceError.badModel("unsupported input")
        }
        return try MLDictionaryFeatureProvider(dictionary: [info.inputName: value])
    }

    /// Resizes (stretching) to the model's square input and writes a normalised NCHW tensor.
    static func tensor(_ image: CGImage, constraint: MLMultiArrayConstraint, imagenet: Bool) throws -> MLMultiArray {
        let shape = constraint.shape.map(\.intValue)
        guard shape.count == 4, shape[1] == 3 else { throw InferenceError.badModel("input shape \(shape)") }
        let h = shape[2], w = shape[3]
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: GPU.srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw InferenceError.badModel("resize failed") }

        let mean: [Float] = imagenet ? [0.485, 0.456, 0.406] : [0, 0, 0]
        let std: [Float] = imagenet ? [0.229, 0.224, 0.225] : [1, 1, 1]
        let array = try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
        let strides = array.strides.map(\.intValue)
        let plane = w * h
        var channels = [Float](repeating: 0, count: 3 * plane)
        for i in 0..<plane {
            for c in 0..<3 {
                channels[c * plane + i] = (Float(pixels[i * 4 + c]) / 255 - mean[c]) / std[c]
            }
        }
        let contiguous = strides == [3 * plane, plane, w, 1]
        switch array.dataType {
        case .float16:
            let p = array.dataPointer.bindMemory(to: Float16.self, capacity: array.count)
            write(channels, w: w, h: h, strides: strides, contiguous: contiguous) { p[$0] = Float16($1) }
        case .float32:
            let p = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
            write(channels, w: w, h: h, strides: strides, contiguous: contiguous) { p[$0] = $1 }
        case .double:
            let p = array.dataPointer.bindMemory(to: Double.self, capacity: array.count)
            write(channels, w: w, h: h, strides: strides, contiguous: contiguous) { p[$0] = Double($1) }
        default:
            throw InferenceError.badModel("input type")
        }
        return array
    }

    private static func write(_ c: [Float], w: Int, h: Int, strides: [Int], contiguous: Bool, _ set: (Int, Float) -> Void) {
        let plane = w * h
        if contiguous {
            for i in 0..<(3 * plane) { set(i, c[i]) }
            return
        }
        for ch in 0..<3 {
            for y in 0..<h {
                for x in 0..<w {
                    set(ch * strides[1] + y * strides[2] + x * strides[3], c[ch * plane + y * w + x])
                }
            }
        }
    }

    // MARK: Output

    /// Reads a 2-D output (the last two dimensions) as floats, top row first.
    static func floats(_ out: MLFeatureProvider, name: String) throws -> ([Float], Int, Int) {
        guard let value = out.featureValue(for: name) else { throw InferenceError.badModel("missing output \(name)") }
        if let buffer = value.imageBufferValue { return try floats(buffer) }
        guard let array = value.multiArrayValue else { throw InferenceError.badModel("output type") }
        let shape = array.shape.map(\.intValue)
        let strides = array.strides.map(\.intValue)
        guard shape.count >= 2 else { throw InferenceError.badModel("output shape \(shape)") }
        let h = shape[shape.count - 2], w = shape[shape.count - 1]
        let sy = strides[strides.count - 2], sx = strides[strides.count - 1]
        var result = [Float](repeating: 0, count: w * h)
        func read<T>(_ type: T.Type, _ conv: (T) -> Float) {
            let p = array.dataPointer.bindMemory(to: T.self, capacity: array.count)
            for y in 0..<h { for x in 0..<w { result[y * w + x] = conv(p[y * sy + x * sx]) } }
        }
        switch array.dataType {
        case .float16: read(Float16.self) { Float($0) }
        case .float32: read(Float.self) { $0 }
        case .double: read(Double.self) { Float($0) }
        default: throw InferenceError.badModel("output data type")
        }
        return (result, w, h)
    }

    static func floats(_ buffer: CVPixelBuffer) throws -> ([Float], Int, Int) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw InferenceError.badModel("empty buffer") }
        var result = [Float](repeating: 0, count: w * h)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        for y in 0..<h {
            let line = base.advanced(by: y * row)
            switch format {
            case kCVPixelFormatType_OneComponent16Half:
                let p = line.bindMemory(to: Float16.self, capacity: w)
                for x in 0..<w { result[y * w + x] = Float(p[x]) }
            case kCVPixelFormatType_OneComponent32Float:
                let p = line.bindMemory(to: Float.self, capacity: w)
                for x in 0..<w { result[y * w + x] = p[x] }
            case kCVPixelFormatType_OneComponent8:
                let p = line.bindMemory(to: UInt8.self, capacity: w)
                for x in 0..<w { result[y * w + x] = Float(p[x]) / 255 }
            default:
                throw InferenceError.badModel("pixel format \(format)")
            }
        }
        return (result, w, h)
    }
}
