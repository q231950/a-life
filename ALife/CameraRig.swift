import ALifeClient
import Foundation
import RealityKit
import CoreGraphics

/// A Sims-style orbit camera in the lot's box: a pivot at your character's
/// head, which follows you wherever you go, up in the lift and into the
/// rooms too, and which the camera turns (yaw) and tilts (pitch) round,
/// `distance` metres back, as far as the walls let it, or, zoomed right out,
/// out of the box, looking in through the sides in its way, which don't show
/// from outside. Zoom right in and it is in your head, looking out through
/// your eyes, and your head fades away so it isn't in the way. Tilt it up
/// past level and it looks up at the sky instead. When something new goes
/// up on the lot, the camera glides over to have a look at it for a few
/// seconds, then back to you. `CameraRigSystem` places the camera every
/// frame, where `CameraReach` says it may be.
@MainActor
final class CameraRig {
    /// Where the camera looks: your head, or what it is having a look at.
    /// It moves, the camera follows.
    let root = Entity()
    private let camera = PerspectiveCamera()

    private var yaw: Float = .pi / 4
    /// How far it tilts down, or below the lowest pitch, up.
    private var tilt: Float = 45 * .pi / 180
    private var distance: Float = 32

    /// From looking up at the sky, through nearly level, to nearly straight
    /// down (see `CameraReach`).
    private let tiltRange: ClosedRange<Float> = (CameraReach.tilt.lowerBound * .pi / 180)...(CameraReach.tilt.upperBound * .pi / 180)
    /// From right in your head to far enough out of the box to see the
    /// whole of it.
    private let distanceRange = CameraReach.distance

    // Values at the start of the current drag or pinch.
    private var dragStart: (yaw: Float, tilt: Float)?
    private var zoomStart: Float?

    init() {
        camera.camera.fieldOfViewInDegrees = CameraReach.fieldOfView
        // Right in your head, a hand's breadth off is still in view: your
        // shirt, looking down, or a wall you stand by.
        camera.camera.near = 0.01
        root.addChild(camera)
        apply()
    }

    /// Has the pivot follow `entity`'s head, `headHeight` metres over its
    /// feet, from now on.
    func follow(_ entity: Entity, headHeight: Float) {
        update { orbit in
            orbit.followed = entity
            orbit.headHeight = headHeight
        }
    }

    /// Glides over to have a look at `point`, in the space of the rig's
    /// parent, from far enough back to see it, for a few seconds, and then
    /// back to whoever it follows.
    func focus(on point: SIMD3<Float>) {
        update { orbit in
            let goal = point + [0, orbit.headHeight, 0]
            let was = orbit.glance
            // From wherever it has got to on its way to the last thing.
            if let was {
                orbit.lag += (was.point - goal) * was.share
            }
            orbit.glance = CameraRigComponent.Glance(point: goal, left: CameraRigComponent.Glance.glide + CameraRigComponent.Glance.stay, away: was?.away ?? 0)
        }
    }

    /// The line of sight from the camera through `point` in a view `size`
    /// points big (from its top left corner), as where it starts and which
    /// way it goes, in the space of `space`. `nil` while the view has no
    /// size. For finding which tile is under your finger.
    func ray(through point: CGPoint, in size: CGSize, relativeTo space: Entity?) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard size.width > 0, size.height > 0 else { return nil }
        // The field of view is up and down the view.
        let tanHalf = tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        let aspect = Float(size.width / size.height)
        let across = (2 * Float(point.x / size.width) - 1) * tanHalf * aspect
        let up = (1 - 2 * Float(point.y / size.height)) * tanHalf
        // The camera looks along its -z.
        let transform = camera.transformMatrix(relativeTo: space)
        let way = transform * SIMD4<Float>(across, up, -1, 0)
        let origin = transform.columns.3
        return (SIMD3(origin.x, origin.y, origin.z), simd_normalize(SIMD3(way.x, way.y, way.z)))
    }

    func drag(by translation: CGSize) {
        let start = dragStart ?? (yaw: yaw, tilt: tilt)
        dragStart = start
        yaw = start.yaw - Float(translation.width) * 0.008
        tilt = (start.tilt + Float(translation.height) * 0.005).clamped(to: tiltRange)
        apply()
    }

    func endDrag() {
        dragStart = nil
    }

    func zoom(by magnification: CGFloat) {
        let start = zoomStart ?? distance
        zoomStart = start
        let scale = Float(max(magnification, 0.01))
        // From right in your head, pinching out starts at the closest.
        let from = start > 0 || scale >= 1 ? start : CameraReach.closest
        distance = reach(from / scale)
        apply()
    }

    func endZoom() {
        zoomStart = nil
    }

    /// Mouse wheel / trackpad scroll on macOS. Each step goes a bit of the
    /// way, so it feels the same close up and far out, and from right in
    /// your head, scrolling out starts at the closest.
    func scroll(by delta: CGFloat) {
        let from = distance > 0 || delta >= 0 ? distance : CameraReach.closest
        distance = reach(from * (1 - Float(delta) * 0.003))
        apply()
    }

    /// `goal` within the camera's reach, right in your head if it is nearer
    /// than the closest it comes otherwise, which a bit of the way at a time
    /// never would.
    private func reach(_ goal: Float) -> Float {
        goal < CameraReach.closest ? distanceRange.lowerBound : goal.clamped(to: distanceRange)
    }

    private func apply() {
        update { orbit in
            orbit.yaw = yaw
            orbit.tilt = tilt
            orbit.distance = distance
        }
    }

    private func update(_ change: (inout CameraRigComponent) -> Void) {
        var orbit = camera.components[CameraRigComponent.self] ?? CameraRigComponent()
        change(&orbit)
        camera.components.set(orbit)
    }
}

/// Where the rig's camera is turned, tilted and zoomed to, whose head it
/// follows, and what it is having a look at. It sits on the camera, a child
/// of the rig's pivot.
struct CameraRigComponent: Component {
    var yaw: Float = 0
    var tilt: Float = 0
    var distance: Float = 0
    /// Whose head the pivot follows: yours.
    var followed: Entity?
    /// How high the head is over the feet of whoever it follows, in metres.
    var headHeight: Float = 0
    /// Something new the camera is having a look at, if anything.
    var glance: Glance?
    /// How far the pivot still is from where it should be after a jump,
    /// such as stepping out of the lift a storey up, which it glides off.
    var lag: SIMD3<Float> = .zero

    /// Where the camera was last put, from the pivot, or `nil` until it has
    /// been, so the first time it goes straight there.
    fileprivate var offset: SIMD3<Float>?
    /// Where the pivot rests when it isn't having a look at anything: the
    /// head it follows, as it was last frame, to tell a walk from a jump.
    fileprivate var home: SIMD3<Float>?
    /// How much of the head it follows was shown last frame.
    fileprivate var headShown: Float = 1

    /// A look at something new, a little way off: over there, a few
    /// seconds' stay, and back.
    struct Glance {
        /// How long it takes to glide over there, and back, in seconds.
        static let glide: Float = 0.8
        /// How long it stays there, in seconds.
        static let stay: Float = 4
        /// The nearest the camera comes to what it looks at, in metres, so
        /// it doesn't look from inside a building.
        static let distance: Float = 16

        /// Where it looks, in the space of the rig's parent.
        var point: SIMD3<Float>
        /// How long until it glides back, in seconds.
        var left: Float
        /// How far over there it has glided, from 0, at the head it
        /// follows, to 1.
        var away: Float

        /// How much of the way over there the pivot is, easing in and out.
        var share: Float { away * away * (3 - 2 * away) }
    }

    /// The parts of the head it follows that fade away as the camera comes
    /// into it: the head, the nose and the name over it.
    static let headParts = ["Head", "Nose", "Label"]
    /// Within this many metres of the middle of the head, it is gone.
    static let headHiddenWithin: Float = 0.2
    /// From this many metres out, it is all there.
    static let headShownFrom: Float = 0.4
}

/// Moves the rig's pivot to the head it follows, or over to what it is
/// having a look at, and places the rig's camera every frame, where
/// `CameraReach` says it may be for the pivot's position just then, so it
/// stays inside the box as you go about, until you zoom it out. It eases
/// there over a few frames, so a quick swing where a wall stops the camera
/// close to the pivot plays out as a short pan. As the camera comes into
/// your head, it fades your head out, and back in as it leaves.
struct CameraRigSystem: System {
    private static let cameras = EntityQuery(where: .has(CameraRigComponent.self))
    /// How quickly the camera catches up, in seconds.
    private static let ease: Float = 0.06
    /// How quickly the pivot catches up after a jump, in seconds.
    private static let catchUp: Float = 0.3
    /// How far a head moves in one frame, in metres, before it is a jump
    /// rather than a walk.
    private static let jump: Float = 0.5

    /// After you have walked or stepped out of the lift this frame, so the
    /// camera is where your head is now.
    static var dependencies: [SystemDependency] { [.after(WalkSystem.self), .after(VisitSystem.self)] }

    init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let deltaTime = Float(context.deltaTime)
        for camera in context.entities(matching: Self.cameras, updatingSystemWhen: .rendering) {
            guard var orbit = camera.components[CameraRigComponent.self], let pivot = camera.parent else { continue }

            // The head it follows, or where it was left, if it follows none.
            let head = orbit.followed.map { $0.position(relativeTo: pivot.parent) + [0, orbit.headHeight, 0] }
            if let head, let last = orbit.home, simd_distance(head, last) > Self.jump {
                orbit.lag += last - head
            }
            let home = head ?? orbit.home ?? pivot.position
            orbit.home = home

            // Over to what it is having a look at, and back.
            var share: Float = 0
            var sight = home
            if var glance = orbit.glance {
                glance.left -= deltaTime
                let step = deltaTime / CameraRigComponent.Glance.glide
                glance.away = glance.left > 0 ? min(glance.away + step, 1) : max(glance.away - step, 0)
                share = glance.share
                sight = glance.point
                orbit.glance = glance.left > 0 || glance.away > 0 ? glance : nil
            }
            orbit.lag *= exp(-deltaTime / Self.catchUp)
            pivot.position = home + (sight - home) * share + orbit.lag

            let distance = orbit.distance + max(0, CameraRigComponent.Glance.distance - orbit.distance) * share
            let view = CameraReach.view(lookingAt: pivot.position, yaw: orbit.yaw, tilt: orbit.tilt, distance: distance)
            let orientation = simd_quatf(angle: view.heading, axis: [0, 1, 0]) * simd_quatf(angle: view.elevation, axis: [1, 0, 0])
            // It eases from where it was round the pivot, so it keeps up
            // with you as you walk, right in your head if it is there.
            var offset = view.eye - pivot.position
            if let was = orbit.offset {
                let ease = 1 - exp(-deltaTime / Self.ease)
                offset = was + (offset - was) * ease
                camera.orientation = simd_slerp(camera.orientation, orientation, ease)
            } else {
                camera.orientation = orientation
            }
            var eye = pivot.position + offset
            // Easing, it could swing past a wall it is stopped at, while it
            // is to be in the box.
            if HorizonPlan.outside(view.eye) == 0 {
                eye = CameraReach.inBox(eye, around: pivot.position)
            }
            camera.position = eye - pivot.position
            orbit.offset = eye - pivot.position

            if let followed = orbit.followed, let head {
                let near = simd_distance(eye, head)
                let shown = min(max((near - CameraRigComponent.headHiddenWithin) / (CameraRigComponent.headShownFrom - CameraRigComponent.headHiddenWithin), 0), 1)
                if shown != orbit.headShown {
                    Self.show(shown, ofHeadOf: followed)
                    orbit.headShown = shown
                }
            }
            camera.components.set(orbit)
        }
    }

    /// Shows `share` of the head of `character`: all of it at 1, none of it
    /// at 0, and see-through in between.
    private static func show(_ share: Float, ofHeadOf character: Entity) {
        for name in CameraRigComponent.headParts {
            guard let part = character.findEntity(named: name) else { continue }
            if share < 1 {
                part.components.set(OpacityComponent(opacity: share))
            } else {
                part.components.remove(OpacityComponent.self)
            }
        }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
