import Foundation

/// A gesture template prepared for $P / $Q point-cloud recognition.
public struct GestureTemplate: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let strokes: [[Point2D]]
    /// Resampled, scale-normalized, centroid-centered point cloud.
    public let normalizedPoints: [Point2D]

    public init(
        id: String,
        name: String,
        points: [Point2D],
        sampleCount: Int = PointCloudRecognizer.defaultSampleCount
    ) {
        self.init(id: id, name: name, strokes: [points], sampleCount: sampleCount)
    }

    public init(
        id: String,
        name: String,
        strokes: [[Point2D]],
        sampleCount: Int = PointCloudRecognizer.defaultSampleCount
    ) {
        let validStrokes = strokes.map { $0.filter(\.isFinite) }.filter { !$0.isEmpty }
        self.id = id
        self.name = name
        self.strokes = validStrokes
        let resampled = PointCloudRecognizer.resample(strokes: validStrokes, count: sampleCount)
        self.normalizedPoints = PointCloudRecognizer.normalize(resampled)
    }
}

/// Result of a point-cloud gesture match.
public struct GestureMatch: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Normalized similarity score in `0...1` where higher is better (`1.0` = identical).
    public let score: Double

    public init(id: String, name: String, score: Double) {
        self.id = id
        self.name = name
        self.score = score
    }
}

/// $P / $Q point-cloud gesture recognizer.
///
/// Resamples strokes to a fixed point count, applies uniform aspect-preserving scale
/// normalization and centroid translation, and computes greedy bidirectional point-cloud
/// distance with early abandoning.
public struct PointCloudRecognizer: Sendable {
    public static let defaultSampleCount = 32
    /// Mean weighted distance (in unit-box space) mapped to a score of `0.0`.
    private static let distanceToZeroScore = 0.5

    public let sampleCount: Int

    public init(sampleCount: Int = PointCloudRecognizer.defaultSampleCount) {
        self.sampleCount = max(4, sampleCount)
    }

    // MARK: - Resampling & Normalization

    /// Total polyline path length for a single stroke.
    public static func pathLength(_ points: [Point2D]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            total += points[i - 1].distance(to: points[i])
        }
        return total
    }

    /// Resamples a single stroke into `count` evenly spaced points along its arc length.
    public static func resample(_ points: [Point2D], count n: Int) -> [Point2D] {
        let valid = points.filter(\.isFinite)
        guard n > 0, let first = valid.first else { return [] }
        if n == 1 { return [first] }
        if valid.count == 1 { return Array(repeating: first, count: n) }

        let totalLength = pathLength(valid)
        guard totalLength > 1e-12 else {
            return Array(repeating: first, count: n)
        }

        let interval = totalLength / Double(n - 1)
        var working = valid
        var result: [Point2D] = [first]
        result.reserveCapacity(n)

        var accumulated = 0.0
        var i = 1
        while i < working.count {
            let prev = working[i - 1]
            let curr = working[i]
            let segLen = prev.distance(to: curr)
            if accumulated + segLen >= interval && segLen > 1e-12 {
                let t = (interval - accumulated) / segLen
                let q = Point2D(
                    x: prev.x + t * (curr.x - prev.x),
                    y: prev.y + t * (curr.y - prev.y)
                )
                result.append(q)
                working.insert(q, at: i)
                accumulated = 0.0
                if result.count == n { break }
                i += 1
            } else {
                accumulated += segLen
                i += 1
            }
        }

        while result.count < n {
            result.append(valid.last!)
        }
        return result
    }

    /// Resamples one or more strokes into `count` total points distributed proportionally by length.
    public static func resample(strokes: [[Point2D]], count n: Int) -> [Point2D] {
        let nonEmpty = strokes.map { $0.filter(\.isFinite) }.filter { !$0.isEmpty }
        guard n > 0, !nonEmpty.isEmpty else { return [] }
        if nonEmpty.count == 1 {
            return resample(nonEmpty[0], count: n)
        }

        let lengths = nonEmpty.map { pathLength($0) }
        let totalLength = lengths.reduce(0, +)
        if totalLength <= 1e-12 {
            return Array(repeating: nonEmpty[0][0], count: n)
        }

        var allocations = [Int](repeating: 1, count: nonEmpty.count)
        let remaining = max(0, n - nonEmpty.count)
        var assigned = nonEmpty.count
        var remainders: [(index: Int, frac: Double)] = []
        for (idx, len) in lengths.enumerated() {
            let exact = Double(remaining) * (len / totalLength)
            let whole = Int(floor(exact))
            allocations[idx] += whole
            assigned += whole
            remainders.append((idx, exact - Double(whole)))
        }

        if assigned < n {
            let sorted = remainders.sorted { $0.frac > $1.frac }
            for i in 0..<(n - assigned) {
                allocations[sorted[i % sorted.count].index] += 1
            }
        } else if assigned > n {
            // Only possible if n < nonEmpty.count
            var result: [Point2D] = []
            for i in 0..<n {
                result.append(nonEmpty[i][0])
            }
            return result
        }

        var combined: [Point2D] = []
        combined.reserveCapacity(n)
        for (idx, stroke) in nonEmpty.enumerated() {
            combined.append(contentsOf: resample(stroke, count: allocations[idx]))
        }
        return combined
    }

    /// Applies uniform aspect-preserving scale normalization and translates centroid to `(0, 0)`.
    public static func normalize(_ points: [Point2D]) -> [Point2D] {
        guard !points.isEmpty else { return [] }

        var minX = Double.infinity
        var maxX = -Double.infinity
        var minY = Double.infinity
        var maxY = -Double.infinity
        for p in points {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }

        let scale = max(maxX - minX, maxY - minY)
        let scaled: [Point2D]
        if scale > 1e-9 {
            scaled = points.map { Point2D(x: ($0.x - minX) / scale, y: ($0.y - minY) / scale) }
        } else {
            scaled = Array(repeating: .zero, count: points.count)
        }

        let invCount = 1.0 / Double(scaled.count)
        var cx = 0.0
        var cy = 0.0
        for p in scaled {
            cx += p.x
            cy += p.y
        }
        cx *= invCount
        cy *= invCount

        return scaled.map { Point2D(x: $0.x - cx, y: $0.y - cy) }
    }

    // MARK: - Recognition

    /// Recognizes a raw stroke against `templates`, returning the highest-scoring match
    /// that meets `scoreThreshold`, or `nil` if no match qualifies.
    public func recognize(
        points: [Point2D],
        templates: [GestureTemplate],
        scoreThreshold: Double = 0.72
    ) -> GestureMatch? {
        recognize(strokes: [points], templates: templates, scoreThreshold: scoreThreshold)
    }

    /// Recognizes a single- or multi-stroke gesture against `templates`.
    public func recognize(
        strokes: [[Point2D]],
        templates: [GestureTemplate],
        scoreThreshold: Double = 0.72
    ) -> GestureMatch? {
        let validStrokes = strokes.map { $0.filter(\.isFinite) }.filter { $0.count >= 2 }
        guard !validStrokes.isEmpty, !templates.isEmpty else { return nil }

        let totalLen = validStrokes.reduce(0.0) { $0 + Self.pathLength($1) }
        guard totalLen > 1e-6 else { return nil }

        let candidate = Self.normalize(Self.resample(strokes: validStrokes, count: sampleCount))
        guard candidate.count == sampleCount else { return nil }

        var bestTemplate: GestureTemplate?
        var bestDistance = Double.infinity

        for template in templates {
            let target: [Point2D]
            if template.normalizedPoints.count == sampleCount {
                target = template.normalizedPoints
            } else {
                target = Self.normalize(Self.resample(strokes: template.strokes, count: sampleCount))
            }
            guard target.count == sampleCount else { continue }

            let dist = greedyCloudMatch(candidate, target, bestSoFar: bestDistance)
            if dist < bestDistance {
                bestDistance = dist
                bestTemplate = template
            }
        }

        guard let winner = bestTemplate, bestDistance.isFinite else { return nil }
        let score = Self.score(fromWeightedDistance: bestDistance, pointCount: sampleCount)
        guard score >= scoreThreshold else { return nil }
        return GestureMatch(id: winner.id, name: winner.name, score: score)
    }

    /// Builds `GestureTemplate`s from `GestureRecognitionConfig` (enabled presets + custom gestures).
    public func templates(
        from config: GestureRecognitionConfig,
        presets: [PresetGesture] = PresetGestures.allPresets(),
        includeDisabled: Bool = false
    ) -> [GestureTemplate] {
        var result: [GestureTemplate] = []
        let presetsById = Dictionary(uniqueKeysWithValues: presets.map { ($0.id, $0) })

        for binding in config.presetBindings {
            guard includeDisabled || binding.enabled else { continue }
            guard let preset = presetsById[binding.presetId] else { continue }
            if sampleCount == Self.defaultSampleCount {
                result.append(contentsOf: preset.templates)
            } else {
                for tmpl in preset.templates {
                    result.append(GestureTemplate(id: tmpl.id, name: tmpl.name, strokes: tmpl.strokes, sampleCount: sampleCount))
                }
            }
        }

        for custom in config.customGestures {
            guard includeDisabled || custom.enabled else { continue }
            for sample in custom.samples {
                result.append(GestureTemplate(id: custom.id.uuidString, name: custom.name, points: sample, sampleCount: sampleCount))
            }
        }

        return result
    }

    /// Recognizes a stroke using enabled preset bindings and custom gestures in `config`.
    public func recognize(
        points: [Point2D],
        config: GestureRecognitionConfig,
        presets: [PresetGesture] = PresetGestures.allPresets()
    ) -> GestureMatch? {
        guard config.enabled else { return nil }
        let activeTemplates = templates(from: config, presets: presets, includeDisabled: false)
        return recognize(points: points, templates: activeTemplates, scoreThreshold: config.scoreThreshold)
    }

    /// Converts greedy weighted cloud distance into a normalized `0...1` similarity score.
    public static func score(fromWeightedDistance distance: Double, pointCount n: Int) -> Double {
        guard distance.isFinite, n > 0 else { return 0.0 }
        let weightSum = Double(n + 1) * 0.5
        let avgDistance = max(0.0, distance) / weightSum
        let raw = 1.0 - (avgDistance / distanceToZeroScore)
        return min(1.0, max(0.0, raw))
    }

    // MARK: - Greedy Cloud Distance ($P / $Q)

    private func greedyCloudMatch(_ a: [Point2D], _ b: [Point2D], bestSoFar: Double) -> Double {
        let n = a.count
        let eps = 0.5
        let step = max(1, Int(floor(pow(Double(n), 1.0 - eps))))
        var minDist = bestSoFar

        var i = 0
        while i < n {
            let d1 = cloudDistance(a, b, start: i, limit: minDist)
            if d1 < minDist { minDist = d1 }
            let d2 = cloudDistance(b, a, start: i, limit: minDist)
            if d2 < minDist { minDist = d2 }
            i += step
        }
        return minDist
    }

    private func cloudDistance(_ pts1: [Point2D], _ pts2: [Point2D], start: Int, limit: Double) -> Double {
        let n = pts1.count
        var sum = 0.0
        var i = start
        let invN = 1.0 / Double(n)
        var stepIndex = 0

        if n <= 64 {
            var matchedMask: UInt64 = 0
            repeat {
                let p1 = pts1[i]
                var bestIdx = -1
                var bestSq = Double.infinity

                var j = 0
                while j < n {
                    if (matchedMask & (UInt64(1) &<< j)) == 0 {
                        let dx = p1.x - pts2[j].x
                        let dy = p1.y - pts2[j].y
                        let dSq = dx * dx + dy * dy
                        if dSq < bestSq {
                            bestSq = dSq
                            bestIdx = j
                        }
                    }
                    j += 1
                }

                if bestIdx >= 0 {
                    matchedMask |= (UInt64(1) &<< bestIdx)
                    let weight = 1.0 - Double(stepIndex) * invN
                    sum += weight * bestSq.squareRoot()
                    if sum >= limit {
                        return sum
                    }
                }

                i += 1
                if i == n { i = 0 }
                stepIndex += 1
            } while i != start
            return sum
        }

        var matched = [Bool](repeating: false, count: n)
        repeat {
            let p1 = pts1[i]
            var bestIdx = -1
            var bestSq = Double.infinity

            for j in 0..<n where !matched[j] {
                let dx = p1.x - pts2[j].x
                let dy = p1.y - pts2[j].y
                let dSq = dx * dx + dy * dy
                if dSq < bestSq {
                    bestSq = dSq
                    bestIdx = j
                }
            }

            if bestIdx >= 0 {
                matched[bestIdx] = true
                let weight = 1.0 - Double(stepIndex) * invN
                sum += weight * bestSq.squareRoot()
                if sum >= limit {
                    return sum
                }
            }

            i += 1
            if i == n { i = 0 }
            stepIndex += 1
        } while i != start

        return sum
    }
}
