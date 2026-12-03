package com.pv.thingsbook.ui.components

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker

enum class FoldablePostureKind {
    FLAT_STANDARD,
    BOOK_HALF_OPENED,
    FLAT_SEPARATING_HINGE,
    TABLETOP_HALF_OPENED
}

data class FoldableDualPaneSplit(
    val canFitDualPane: Boolean,
    val hingeGapDp: Dp,
    val inspectorWidthDp: Dp,
    val shouldAutoCollapseSidebarOnInspectorToggle: Boolean
)

data class FoldablePostureInfo(
    val kind: FoldablePostureKind = FoldablePostureKind.FLAT_STANDARD,
    val hingeLeftDp: Float = 0f,
    val hingeRightDp: Float = 0f,
    val hingeTopDp: Float = 0f,
    val hingeBottomDp: Float = 0f
) {
    val hasVerticalHinge: Boolean
        get() = kind == FoldablePostureKind.BOOK_HALF_OPENED ||
            kind == FoldablePostureKind.FLAT_SEPARATING_HINGE

    val isTabletop: Boolean
        get() = kind == FoldablePostureKind.TABLETOP_HALF_OPENED

    val hingeWidthDp: Float
        get() = (hingeRightDp - hingeLeftDp).coerceAtLeast(0f)

    companion object {
        const val MIN_UNFOLDED_DUAL_PANE_WIDTH_DP = 640f
        const val AUTO_COLLAPSE_SIDEBAR_MAX_SCREEN_WIDTH_DP = 960f

        fun computeDualPaneSplit(
            detailWidthDp: Float,
            screenWidthDp: Float,
            sidebarOffsetDp: Float,
            posture: FoldablePostureInfo,
            defaultInspectorWidthDp: Float = WORKSPACE_INSPECTOR_PANEL_WIDTH_DP.toFloat()
        ): FoldableDualPaneSplit {
            val canFit = detailWidthDp >= MIN_UNFOLDED_DUAL_PANE_WIDTH_DP ||
                (posture.hasVerticalHinge && detailWidthDp >= 580f)
            val autoCollapseSidebar = screenWidthDp < AUTO_COLLAPSE_SIDEBAR_MAX_SCREEN_WIDTH_DP

            if (!canFit) {
                return FoldableDualPaneSplit(
                    canFitDualPane = false,
                    hingeGapDp = 0.dp,
                    inspectorWidthDp = defaultInspectorWidthDp.dp,
                    shouldAutoCollapseSidebarOnInspectorToggle = autoCollapseSidebar
                )
            }

            // When unfolded with a vertical hinge and sidebar collapsed (or hinge inside detail area),
            // align the split right onto the physical hinge crease so neither pane straddles the fold!
            if (posture.hasVerticalHinge) {
                val localHingeLeft = posture.hingeLeftDp - sidebarOffsetDp
                val localHingeRight = posture.hingeRightDp - sidebarOffsetDp
                val rightHalfWidth = detailWidthDp - localHingeRight
                if (localHingeLeft >= 260f && rightHalfWidth in 260f..520f) {
                    val safeGap = maxOf(posture.hingeWidthDp, 8f)
                    return FoldableDualPaneSplit(
                        canFitDualPane = true,
                        hingeGapDp = safeGap.dp,
                        inspectorWidthDp = rightHalfWidth.coerceIn(280f, 460f).dp,
                        shouldAutoCollapseSidebarOnInspectorToggle = autoCollapseSidebar
                    )
                }
            }

            // Compact unfolded foldable / tablet (640..939dp): balanced 44% inspector (clamped 296..344dp)
            val adaptiveInspector = if (detailWidthDp < 940f) {
                (detailWidthDp * 0.44f).coerceIn(288f, defaultInspectorWidthDp)
            } else {
                defaultInspectorWidthDp
            }

            return FoldableDualPaneSplit(
                canFitDualPane = true,
                hingeGapDp = 0.dp,
                inspectorWidthDp = adaptiveInspector.dp,
                shouldAutoCollapseSidebarOnInspectorToggle = autoCollapseSidebar
            )
        }
    }
}

private tailrec fun Context.resolveFoldableHostActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.resolveFoldableHostActivity()
    else -> null
}

@Composable
fun rememberFoldablePostureInfo(): FoldablePostureInfo {
    val context = LocalContext.current
    val density = LocalDensity.current.density.coerceAtLeast(1f)
    val activity: Activity? = remember(context) { context.resolveFoldableHostActivity() }
    var posture by remember { mutableStateOf(FoldablePostureInfo()) }

    LaunchedEffect(activity, density) {
        val hostActivity = activity ?: return@LaunchedEffect
        runCatching {
            WindowInfoTracker.getOrCreate(hostActivity)
                .windowLayoutInfo(hostActivity)
                .collect { layoutInfo ->
                    val folding = layoutInfo.displayFeatures
                        .filterIsInstance<FoldingFeature>()
                        .firstOrNull()
                    posture = if (folding == null) {
                        FoldablePostureInfo()
                    } else {
                        val b = folding.bounds
                        val kind = when {
                            folding.orientation == FoldingFeature.Orientation.VERTICAL &&
                                folding.state == FoldingFeature.State.HALF_OPENED ->
                                FoldablePostureKind.BOOK_HALF_OPENED
                            folding.orientation == FoldingFeature.Orientation.VERTICAL &&
                                folding.isSeparating ->
                                FoldablePostureKind.FLAT_SEPARATING_HINGE
                            folding.orientation == FoldingFeature.Orientation.HORIZONTAL &&
                                folding.state == FoldingFeature.State.HALF_OPENED ->
                                FoldablePostureKind.TABLETOP_HALF_OPENED
                            else -> FoldablePostureKind.FLAT_STANDARD
                        }
                        FoldablePostureInfo(
                            kind = kind,
                            hingeLeftDp = b.left / density,
                            hingeRightDp = b.right / density,
                            hingeTopDp = b.top / density,
                            hingeBottomDp = b.bottom / density
                        )
                    }
                }
        }
    }

    return posture
}
