import CoreGraphics
import Foundation

public enum IOSFormFactorPosture: String, Codable, Equatable, Hashable, Sendable {
    /// Folded iPhone cover display or narrow iPad Slide Over (< 600pt)
    case compactPhone = "COMPACT_PHONE"
    /// Unfolded iPhone Duo / Foldable inner book posture (vertical center crease, dual-leaf 50/50)
    case duoFoldableBook = "DUO_FOLDABLE_BOOK"
    /// Half-opened / landscape tabletop posture on foldable phone
    case duoFoldableTabletop = "DUO_FOLDABLE_TABLETOP"
    /// Medium iPad Portrait or 2/3 Split View (600..<980pt): 2 active panes (Sidebar+Canvas or Canvas+Inspector)
    case iPadSplitTwoColumn = "IPAD_SPLIT_TWO_COLUMN"
    /// Wide iPad Landscape / Stage Manager (>= 980pt): full 3-column desktop workspace (Sidebar + Canvas + Inspector)
    case iPadDesktopThreeColumn = "IPAD_DESKTOP_THREE_COLUMN"
}

public struct IOSResolvedWorkspaceGeometry: Equatable, Sendable {
    public let posture: IOSFormFactorPosture
    public let showPersistentSidebar: Bool
    public let showSideBySideInspector: Bool
    public let sidebarWidth: CGFloat
    public let hingeSafeGutterWidth: CGFloat
    public let leftCanvasWidth: CGFloat
    public let inspectorWidth: CGFloat
    public let shouldOpenTaskInlineInInspector: Bool
    public let autoCollapsedSidebarForInspector: Bool

    public init(
        posture: IOSFormFactorPosture,
        showPersistentSidebar: Bool,
        showSideBySideInspector: Bool,
        sidebarWidth: CGFloat,
        hingeSafeGutterWidth: CGFloat,
        leftCanvasWidth: CGFloat,
        inspectorWidth: CGFloat,
        shouldOpenTaskInlineInInspector: Bool,
        autoCollapsedSidebarForInspector: Bool
    ) {
        self.posture = posture
        self.showPersistentSidebar = showPersistentSidebar
        self.showSideBySideInspector = showSideBySideInspector
        self.sidebarWidth = sidebarWidth
        self.hingeSafeGutterWidth = hingeSafeGutterWidth
        self.leftCanvasWidth = leftCanvasWidth
        self.inspectorWidth = inspectorWidth
        self.shouldOpenTaskInlineInInspector = shouldOpenTaskInlineInInspector
        self.autoCollapsedSidebarForInspector = autoCollapsedSidebarForInspector
    }
}

public enum IOSAdaptivePostureEngine {
    public static let minDualPaneWidth: CGFloat = 600.0
    public static let minThreeColumnPadWidth: CGFloat = 980.0
    public static let autoCollapseSidebarMaxWidth: CGFloat = 960.0
    public static let defaultPadSidebarWidth: CGFloat = 264.0
    public static let defaultPadInspectorWidth: CGFloat = 340.0
    public static let defaultDuoHingeSafeGutter: CGFloat = 14.0

    public static func classifyPosture(
        windowSize: CGSize,
        isPadIdiom: Bool,
        explicitVerticalHingeX: Range<CGFloat>? = nil,
        explicitHorizontalHingeY: Range<CGFloat>? = nil
    ) -> IOSFormFactorPosture {
        let w = max(0, windowSize.width)
        let h = max(1, windowSize.height)

        // Explicit hardware hinge overrides
        if explicitHorizontalHingeY != nil && w >= minDualPaneWidth {
            return .duoFoldableTabletop
        }
        if explicitVerticalHingeX != nil && w >= 580.0 {
            return .duoFoldableBook
        }

        // Compact phone cover screen or iPad Slide Over / 1/3 Split View
        if w < minDualPaneWidth {
            return .compactPhone
        }

        // Non-iPad idiom with unfolded >= 600pt width -> iPhone Duo / Foldable inner display!
        if !isPadIdiom {
            if h <= 460.0 && w >= 640.0 {
                return .duoFoldableTabletop
            }
            return .duoFoldableBook
        }

        // iPadOS idiom: 2-column Split View / Portrait vs 3-column Desktop Pro Landscape
        if w >= minThreeColumnPadWidth {
            return .iPadDesktopThreeColumn
        }
        return .iPadSplitTwoColumn
    }

    public static func resolveGeometry(
        windowSize: CGSize,
        isPadIdiom: Bool,
        isSidebarVisible: Bool,
        isInspectorVisible: Bool,
        explicitVerticalHingeX: Range<CGFloat>? = nil,
        explicitHorizontalHingeY: Range<CGFloat>? = nil
    ) -> IOSResolvedWorkspaceGeometry {
        let totalW = max(320.0, windowSize.width)
        let posture = classifyPosture(
            windowSize: windowSize,
            isPadIdiom: isPadIdiom,
            explicitVerticalHingeX: explicitVerticalHingeX,
            explicitHorizontalHingeY: explicitHorizontalHingeY
        )

        switch posture {
        case .compactPhone:
            return IOSResolvedWorkspaceGeometry(
                posture: .compactPhone,
                showPersistentSidebar: false,
                showSideBySideInspector: false,
                sidebarWidth: 0,
                hingeSafeGutterWidth: 0,
                leftCanvasWidth: totalW,
                inspectorWidth: 0,
                shouldOpenTaskInlineInInspector: false,
                autoCollapsedSidebarForInspector: false
            )

        case .duoFoldableBook:
            // Unfolded iPhone Duo Book: align the split cleanly onto the center crease
            // so left leaf = List/Board/Navigation and right leaf = Inspector / Task Editor!
            if !isInspectorVisible {
                // If user explicitly hid the right leaf inspector, show sidebar on left leaf + canvas on right leaf
                let gutter: CGFloat = explicitVerticalHingeX.map { max(defaultDuoHingeSafeGutter, $0.upperBound - $0.lowerBound) } ?? defaultDuoHingeSafeGutter
                let leftW: CGFloat
                if let hinge = explicitVerticalHingeX, hinge.lowerBound >= 240, totalW - hinge.upperBound >= 240 {
                    leftW = hinge.lowerBound
                } else {
                    leftW = floor((totalW - gutter) * 0.44)
                }
                let rightW = max(260.0, totalW - leftW - gutter)
                return IOSResolvedWorkspaceGeometry(
                    posture: .duoFoldableBook,
                    showPersistentSidebar: isSidebarVisible,
                    showSideBySideInspector: false,
                    sidebarWidth: isSidebarVisible ? leftW : 0,
                    hingeSafeGutterWidth: isSidebarVisible ? gutter : 0,
                    leftCanvasWidth: isSidebarVisible ? rightW : totalW,
                    inspectorWidth: 0,
                    shouldOpenTaskInlineInInspector: false,
                    autoCollapsedSidebarForInspector: false
                )
            }

            let gutter: CGFloat = explicitVerticalHingeX.map { max(defaultDuoHingeSafeGutter, $0.upperBound - $0.lowerBound) } ?? defaultDuoHingeSafeGutter
            let leftLeaf: CGFloat
            let rightLeaf: CGFloat
            if let hinge = explicitVerticalHingeX, hinge.lowerBound >= 250, (totalW - hinge.upperBound) >= 250 {
                leftLeaf = hinge.lowerBound
                rightLeaf = totalW - hinge.upperBound
            } else {
                let half = floor((totalW - gutter) * 0.5)
                leftLeaf = half
                rightLeaf = totalW - half - gutter
            }
            return IOSResolvedWorkspaceGeometry(
                posture: .duoFoldableBook,
                showPersistentSidebar: false,
                showSideBySideInspector: true,
                sidebarWidth: 0,
                hingeSafeGutterWidth: gutter,
                leftCanvasWidth: leftLeaf,
                inspectorWidth: rightLeaf,
                shouldOpenTaskInlineInInspector: true,
                autoCollapsedSidebarForInspector: isSidebarVisible
            )

        case .duoFoldableTabletop:
            // Tabletop mode uses top/bottom split; horizontally full width
            return IOSResolvedWorkspaceGeometry(
                posture: .duoFoldableTabletop,
                showPersistentSidebar: false,
                showSideBySideInspector: isInspectorVisible,
                sidebarWidth: 0,
                hingeSafeGutterWidth: 0,
                leftCanvasWidth: totalW,
                inspectorWidth: totalW,
                shouldOpenTaskInlineInInspector: isInspectorVisible,
                autoCollapsedSidebarForInspector: false
            )

        case .iPadSplitTwoColumn:
            // On 600..<980pt iPad (Portrait or 2/3 Split View), we fit 2 panes cleanly:
            // If Inspector is open, auto-collapse Sidebar (user opens Sidebar via drawer sheet/popover)
            // so Canvas + Inspector each get comfortable breathing room!
            if isInspectorVisible {
                let inspW = min(defaultPadInspectorWidth, max(288.0, floor(totalW * 0.44)))
                let canvasW = max(300.0, totalW - inspW)
                return IOSResolvedWorkspaceGeometry(
                    posture: .iPadSplitTwoColumn,
                    showPersistentSidebar: false,
                    showSideBySideInspector: true,
                    sidebarWidth: 0,
                    hingeSafeGutterWidth: 1,
                    leftCanvasWidth: canvasW,
                    inspectorWidth: inspW,
                    shouldOpenTaskInlineInInspector: true,
                    autoCollapsedSidebarForInspector: isSidebarVisible
                )
            } else {
                let sideW: CGFloat = isSidebarVisible ? min(defaultPadSidebarWidth, floor(totalW * 0.36)) : 0
                let canvasW = max(320.0, totalW - sideW)
                return IOSResolvedWorkspaceGeometry(
                    posture: .iPadSplitTwoColumn,
                    showPersistentSidebar: isSidebarVisible,
                    showSideBySideInspector: false,
                    sidebarWidth: sideW,
                    hingeSafeGutterWidth: 0,
                    leftCanvasWidth: canvasW,
                    inspectorWidth: 0,
                    shouldOpenTaskInlineInInspector: false,
                    autoCollapsedSidebarForInspector: false
                )
            }

        case .iPadDesktopThreeColumn:
            // Wide iPad Landscape (>= 980pt): Sidebar + Canvas + Inspector all fit side-by-side!
            let sideW: CGFloat = isSidebarVisible ? defaultPadSidebarWidth : 0
            let inspW: CGFloat = isInspectorVisible ? defaultPadInspectorWidth : 0
            let canvasW = max(360.0, totalW - sideW - inspW)
            return IOSResolvedWorkspaceGeometry(
                posture: .iPadDesktopThreeColumn,
                showPersistentSidebar: isSidebarVisible,
                showSideBySideInspector: isInspectorVisible,
                sidebarWidth: sideW,
                hingeSafeGutterWidth: isInspectorVisible ? 1 : 0,
                leftCanvasWidth: canvasW,
                inspectorWidth: inspW,
                shouldOpenTaskInlineInInspector: isInspectorVisible,
                autoCollapsedSidebarForInspector: false
            )
        }
    }
}
