import Foundation
import Vision
import ImageIO

func measure(_ path: String) -> [[Double]] {
    let req = VNDetectFaceLandmarksRequest()
    let handler = VNImageRequestHandler(url:URL(fileURLWithPath:path),options:[:])
    do { try handler.perform([req]) } catch { return [] }
    var rows = [[Double]]()
    for face in req.results as? [VNFaceObservation] ?? [] {
        guard let marks = face.landmarks, let inner = marks.innerLips, let outer = marks.outerLips else { continue }
        let b=face.boundingBox
        func extent(_ region: VNFaceLandmarkRegion2D) -> (Double,Double) {
            let points = region.normalizedPoints
            let x=points.map { Double($0.x) }, y=points.map { Double($0.y) }
            return ((x.max() ?? 0)-(x.min() ?? 0),(y.max() ?? 0)-(y.min() ?? 0))
        }
        let mouth=extent(outer)
        let open=extent(inner).1 / max(0.01,mouth.0)
        var row: [Double] = [Double(b.minX),Double(1-b.maxY),Double(b.width),Double(b.height),open,mouth.0,mouth.1,face.yaw?.doubleValue ?? 0,face.roll?.doubleValue ?? 0]
        // Pupil displacement is measured relative to both corners of each eye.
        func iris(_ eye: VNFaceLandmarkRegion2D?, _ pupil: VNFaceLandmarkRegion2D?) -> [Double]? {
            guard let pts=eye?.normalizedPoints, let pt=pupil?.normalizedPoints.first,
                  let a=pts.min(by: {$0.x < $1.x}), let z=pts.max(by: {$0.x < $1.x}) else { return nil }
            let dx=Double(z.x-a.x), dy=Double(z.y-a.y)
            let len=dx*dx+dy*dy
            guard len > 0.008 else { return nil }
            let x=Double(pt.x-a.x), y=Double(pt.y-a.y)
            let u=(x*dx+y*dy)/len-0.5
            guard abs(u)<0.44 else { return nil }
            return [u,(y*dx-x*dy)/len]
        }
        if let l=iris(marks.leftEye,marks.leftPupil), let r=iris(marks.rightEye,marks.rightPupil), abs(l[0]-r[0])<0.2 {
            row += [(l[0]+r[0])/2,(l[1]+r[1])/2,1]
        } else { row += [0,0,0] }
        if row.allSatisfy({ $0.isFinite }) { rows.append(row) }
    }
    return rows.sorted { $0[2]>$1[2] }
}
var results = [[[Double]]]()
for path in CommandLine.arguments.dropFirst() {
    results.append(autoreleasepool { measure(path) })
}
FileHandle.standardOutput.write(try JSONEncoder().encode(results))
