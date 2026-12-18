package com.airlink.mobile.ui

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Phone
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.airlink.mobile.crypto.AirLinkAccountManager
import com.airlink.mobile.network.AirLinkWebSocketManager
import com.airlink.mobile.network.DiscoveredDevice
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - Monochromatic Apple Color Palette
private val CanvasBg = Color(0xFFFBFBFD)
private val CardBg = Color(0xFFFFFFFF)
private val CardBorder = Color(0x0F000000)
private val TextPrimary = Color(0xFF1D1D1F)
private val TextSecondary = Color(0xFF86868B)
private val AccentBlue = Color(0xFF0071E3)
private val ActiveGreen = Color(0xFF34C759)
private val DangerRed = Color(0xFFFF3B30)
private val WarningAmber = Color(0xFFFF9500)

// =============================================================================
// SCREEN 1: Scanning Screen (Unpaired)
// =============================================================================

@Composable
fun ScanningScreen(
    discoveredDevices: List<DiscoveredDevice>,
    onPairClicked: (DiscoveredDevice) -> Unit,
    isPhoneRinging: Boolean = false,
    onStopRinging: () -> Unit = {},
    modifier: Modifier = Modifier
) {
    var showAccountDialog by remember { mutableStateOf(false) }
    if (showAccountDialog) {
        AirLinkAccountDialog(onDismiss = { showAccountDialog = false })
    }

    Box(modifier = modifier.fillMaxSize().background(CanvasBg)) {
        // High-Priority Find My Phone Overlay
        FindMyPhoneOverlay(
            isPhoneRinging = isPhoneRinging,
            onStopRinging = onStopRinging,
            modifier = Modifier.zIndex(100f)
        )

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .windowInsetsPadding(WindowInsets.navigationBars)
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Spacer(modifier = Modifier.height(20.dp))

            // Title and Subtitle
            Text(
                text = "AirLink",
                fontSize = 36.sp,
                fontWeight = FontWeight.Bold,
                color = TextPrimary,
                letterSpacing = (-0.5).sp
            )
            Spacer(modifier = Modifier.height(6.dp))
            Text(
                text = "Seamless Android & macOS Continuity",
                fontSize = 15.sp,
                fontWeight = FontWeight.Normal,
                color = TextSecondary,
                textAlign = TextAlign.Center
            )

            Spacer(modifier = Modifier.height(12.dp))
            AirLinkAccountPill(onClick = { showAccountDialog = true })

            Spacer(modifier = Modifier.height(20.dp))

            // Pulsing Radar Animation
            RadarPulseAnimation(
                statusText = if (discoveredDevices.isEmpty()) "Searching for Macs..." else "Nearby Macs Detected"
            )

            Spacer(modifier = Modifier.height(32.dp))

            // Available Devices Section Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "AVAILABLE DEVICES",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextSecondary,
                    letterSpacing = 1.sp
                )
                Spacer(modifier = Modifier.weight(1f))
                Text(
                    text = "${discoveredDevices.size} found",
                    fontSize = 12.sp,
                    color = AccentBlue,
                    fontWeight = FontWeight.Medium
                )
            }

            Spacer(modifier = Modifier.height(8.dp))

            // Devices List or Empty State (Strictly HIDE IP Address)
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                contentPadding = PaddingValues(bottom = 24.dp)
            ) {
                if (discoveredDevices.isEmpty()) {
                    item {
                        EmptyScanningCard()
                    }
                } else {
                    items(discoveredDevices, key = { it.id }) { device ->
                        AvailableDeviceCard(
                            device = device,
                            onPair = { onPairClicked(device) }
                        )
                    }
                }
            }
        }
    }
}

/**
 * Pulsing Radar Canvas with smooth expanding concentric waves.
 */
@Composable
private fun RadarPulseAnimation(
    statusText: String,
    modifier: Modifier = Modifier
) {
    val transition = rememberInfiniteTransition(label = "RadarWave")

    val wave1 by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 2400, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "Wave1"
    )

    val wave2 by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 2400, delayMillis = 800, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "Wave2"
    )

    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Box(
            modifier = Modifier.size(180.dp),
            contentAlignment = Alignment.Center
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val maxRadius = size.minDimension / 2f

                listOf(wave1, wave2).forEach { progress ->
                    val radius = maxRadius * progress
                    val alpha = (1f - progress).coerceIn(0f, 1f) * 0.45f
                    drawCircle(
                        color = AccentBlue.copy(alpha = alpha),
                        radius = radius,
                        style = Stroke(width = 2.5.dp.toPx())
                    )
                }
            }

            // Center Mac Glowing Orb
            Box(
                modifier = Modifier
                    .size(68.dp)
                    .shadow(
                        elevation = 12.dp,
                        shape = CircleShape,
                        spotColor = AccentBlue.copy(alpha = 0.35f)
                    )
                    .background(Color.White, CircleShape),
                contentAlignment = Alignment.Center
            ) {
                MacLaptopCanvasIcon(
                    modifier = Modifier.size(32.dp),
                    tint = AccentBlue
                )
            }
        }

        Spacer(modifier = Modifier.height(14.dp))

        Text(
            text = statusText,
            fontSize = 14.sp,
            fontWeight = FontWeight.Medium,
            color = TextPrimary
        )
    }
}

/**
 * Visually appealing Available Device Card with laptop icon, name, and pill-shaped Pair button.
 * Technical IP address is strictly hidden for Apple-like minimalism.
 */
@Composable
private fun AvailableDeviceCard(
    device: DiscoveredDevice,
    onPair: () -> Unit
) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onPair)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(46.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(AccentBlue.copy(alpha = 0.10f)),
                contentAlignment = Alignment.Center
            ) {
                MacLaptopCanvasIcon(
                    modifier = Modifier.size(24.dp),
                    tint = AccentBlue
                )
            }

            Spacer(modifier = Modifier.width(14.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = device.name,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(2.dp))
                Text(
                    text = "Nearby Mac",
                    fontSize = 12.sp,
                    color = TextSecondary
                )
            }

            // Pill-shaped Pair button
            Button(
                onClick = onPair,
                shape = RoundedCornerShape(24.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = Color.Black,
                    contentColor = Color.White
                ),
                contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
                elevation = ButtonDefaults.buttonElevation(defaultElevation = 0.dp)
            ) {
                Text(
                    text = "Pair",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }
        }
    }
}

@Composable
private fun EmptyScanningCard() {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(28.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                text = "Looking for your Mac...",
                fontSize = 15.sp,
                fontWeight = FontWeight.Medium,
                color = TextPrimary
            )
            Spacer(modifier = Modifier.height(6.dp))
            Text(
                text = "Ensure AirLink is running in your Mac menu bar and both devices are connected to the same Wi-Fi network.",
                fontSize = 13.sp,
                color = TextSecondary,
                textAlign = TextAlign.Center,
                lineHeight = 18.sp
            )
        }
    }
}

// =============================================================================
// SCREEN 2: Active Connection Screen (Paired Dashboard)
// =============================================================================

@Composable
fun ActiveConnectionScreen(
    macName: String,
    batteryLevel: Int,
    isCharging: Boolean,
    isMirroringActive: Boolean,
    clipboardSyncActive: Boolean = true,
    lastClipboardSyncTimestamp: Long = 0L,
    callHandlingPermissionsGranted: Boolean = false,
    isTouchInjectionEnabled: Boolean = true,
    isPhoneRinging: Boolean = false,
    initialPortalUri: Uri? = null,
    onInitialPortalConsumed: () -> Unit = {},
    showCameraPrompt: Boolean = false,
    onAllowCamera: () -> Unit = {},
    onDeclineCamera: () -> Unit = {},
    onStartMirroring: () -> Unit,
    onStopMirroring: () -> Unit,
    onStopRinging: () -> Unit = {},
    onGrantCallPermissions: () -> Unit = {},
    onOpenAccessibilitySettings: () -> Unit = {},
    onDisconnect: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val coroutineScope = rememberCoroutineScope()
    var portalUri by remember { mutableStateOf<Uri?>(null) }
    var portalFileName by remember { mutableStateOf("") }
    var isSendingPortalFile by remember { mutableStateOf(false) }

    LaunchedEffect(initialPortalUri) {
        if (initialPortalUri != null) {
            var resolvedName = "Shared File"
            context.contentResolver.query(initialPortalUri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        resolvedName = cursor.getString(idx) ?: resolvedName
                    }
                }
            }
            portalFileName = resolvedName
            portalUri = initialPortalUri
            AirLinkWebSocketManager.sendPortalPrepare(resolvedName)
            onInitialPortalConsumed()
        }
    }

    val filePickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri != null) {
            var resolvedName = "Selected File"
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        resolvedName = cursor.getString(idx) ?: resolvedName
                    }
                }
            }
            portalFileName = resolvedName
            portalUri = uri
            AirLinkWebSocketManager.sendPortalPrepare(resolvedName)
        }
    }

    val blurModifier = if (portalUri != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        Modifier.blur(18.dp)
    } else {
        Modifier
    }

    var showActiveAccountDialog by remember { mutableStateOf(false) }
    if (showActiveAccountDialog) {
        AirLinkAccountDialog(onDismiss = { showActiveAccountDialog = false })
    }

    if (showCameraPrompt) {
        AlertDialog(
            onDismissRequest = onDeclineCamera,
            title = {
                Text(
                    text = "Continuity Camera",
                    fontWeight = FontWeight.Bold,
                    fontSize = 18.sp
                )
            },
            text = {
                Text(
                    text = "$macName wants to use your phone's camera wirelessly.",
                    fontSize = 14.sp,
                    color = TextSecondary
                )
            },
            confirmButton = {
                Button(onClick = onAllowCamera) {
                    Text("Allow")
                }
            },
            dismissButton = {
                TextButton(onClick = onDeclineCamera) {
                    Text("Decline", color = DangerRed)
                }
            }
        )
    }

    Box(modifier = modifier.fillMaxSize().background(CanvasBg)) {
        // High-Priority Find My Phone Overlay (AnimatedVisibility)
        FindMyPhoneOverlay(
            isPhoneRinging = isPhoneRinging,
            onStopRinging = onStopRinging,
            modifier = Modifier.zIndex(100f)
        )

        // Canopy-Style Portal Drop Overlay
        PortalDropOverlay(
            uri = portalUri,
            fileName = portalFileName,
            macName = macName,
            isSending = isSendingPortalFile,
            onBeam = {
                val targetUri = portalUri ?: return@PortalDropOverlay
                if (isSendingPortalFile) return@PortalDropOverlay
                isSendingPortalFile = true
                coroutineScope.launch {
                    val startMs = System.currentTimeMillis()
                    AirLinkWebSocketManager.sendFileUri(context, targetUri)
                    val elapsed = System.currentTimeMillis() - startMs
                    if (elapsed < 650L) {
                        kotlinx.coroutines.delay(650L - elapsed)
                    }
                    isSendingPortalFile = false
                    portalUri = null
                    portalFileName = ""
                }
            },
            onCancel = {
                AirLinkWebSocketManager.sendPortalCancel()
                portalUri = null
                portalFileName = ""
                isSendingPortalFile = false
            },
            modifier = Modifier.zIndex(90f)
        )

        Column(
            modifier = Modifier
                .fillMaxSize()
                .then(blurModifier)
                .statusBarsPadding()
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Spacer(modifier = Modifier.height(12.dp))

            // Top Brand Row + Compact Account Badge (matching reference layout)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "AirLink",
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                    color = TextPrimary,
                    letterSpacing = (-0.5).sp
                )
                AirLinkAccountPill(onClick = { showActiveAccountDialog = true })
            }

            Spacer(modifier = Modifier.height(14.dp))

            // 1. Top Section: Connected Mac Name & macOS Battery Indicator
            ConnectedHeader(
                macName = macName,
                batteryLevel = batteryLevel,
                isCharging = isCharging
            )

            val hasNotifAccess = com.airlink.mobile.notifications.AirLinkNotificationListener.isPermissionGranted(context)
            if (!hasNotifAccess) {
                Spacer(modifier = Modifier.height(10.dp))
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            com.airlink.mobile.notifications.AirLinkNotificationListener.openSettings(context)
                        },
                    shape = RoundedCornerShape(14.dp),
                    color = WarningAmber.copy(alpha = 0.12f),
                    border = BorderStroke(1.dp, WarningAmber.copy(alpha = 0.35f))
                ) {
                    Text(
                        text = "Tap to Enable Phone Notifications & Spotify Sync",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = WarningAmber,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }

            Spacer(modifier = Modifier.height(18.dp))

            // 2. Middle Section: 2x2 Grid of Frosted-Glass Style Widgets
            Text(
                text = "CONTINUITY",
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = TextSecondary,
                letterSpacing = 1.sp,
                maxLines = 1,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp)
            )

            Spacer(modifier = Modifier.height(10.dp))

            val isRecentlySynced = (System.currentTimeMillis() - lastClipboardSyncTimestamp) < 2500L

            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    // Widget 1: Universal Clipboard with Sync Pulse Animation
                    ClipboardWidgetCard(
                        isActive = clipboardSyncActive,
                        isRecentlySynced = isRecentlySynced,
                        modifier = Modifier.weight(1f)
                    )

                    // Widget 2: AirDrop Portal File Beaming
                    FeatureWidgetCard(
                        title = "AirDrop Portal",
                        status = "Tap to Beam",
                        icon = Icons.Default.Share,
                        isActive = true,
                        accentColor = Color(0xFF5856D6),
                        customIcon = {
                            AppleAirDropIcon(
                                tint = Color(0xFF5856D6),
                                modifier = Modifier.size(26.dp)
                            )
                        },
                        onClick = { filePickerLauncher.launch(arrayOf("*/*")) },
                        modifier = Modifier.weight(1f)
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    // Widget 3: Calls & SMS (with Grant Permissions trigger if missing)
                    CallQuickReplyWidgetCard(
                        isPermissionGranted = callHandlingPermissionsGranted,
                        onGrantClicked = onGrantCallPermissions,
                        modifier = Modifier.weight(1f)
                    )

                    // Widget 4: Screen Mirroring & Touch Injection Status
                    ScreenMirrorWidgetCard(
                        isMirroringActive = isMirroringActive,
                        isTouchInjectionEnabled = isTouchInjectionEnabled,
                        onOpenSettings = onOpenAccessibilitySettings,
                        modifier = Modifier.weight(1f)
                    )
                }

                // Unified 2-Column Pill Card: Continuity Camera | Now Playing Sync
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = CardBg,
                    border = BorderStroke(1.dp, CardBorder),
                    shadowElevation = 2.dp,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(
                            modifier = Modifier.weight(1f),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            AppleCameraIcon(
                                tint = Color(0xFF3F51B5),
                                modifier = Modifier.size(20.dp)
                            )
                            Column {
                                Text(
                                    text = "Continuity Camera",
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = TextPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = "Ready",
                                    fontSize = 11.sp,
                                    color = TextSecondary
                                )
                            }
                        }

                        Box(
                            modifier = Modifier
                                .padding(horizontal = 10.dp)
                                .width(1.dp)
                                .height(28.dp)
                                .background(CardBorder)
                        )

                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .clickable {
                                    if (!hasNotifAccess) {
                                        com.airlink.mobile.notifications.AirLinkNotificationListener.openSettings(context)
                                    }
                                },
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            AppleMusicNoteIcon(
                                tint = Color(0xFFFF2D55),
                                modifier = Modifier.size(20.dp)
                            )
                            Column {
                                Text(
                                    text = "Now Playing Sync",
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = TextPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = if (hasNotifAccess) "Synced" else "Enable Access",
                                    fontSize = 11.sp,
                                    color = if (hasNotifAccess) TextSecondary else WarningAmber
                                )
                            }
                        }
                    }
                }
            }

            Spacer(modifier = Modifier.weight(1f))

            // 3. Bottom Section: Dynamic Mirroring Action Button
            if (isMirroringActive) {
                Button(
                    onClick = onStopMirroring,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(54.dp),
                    shape = RoundedCornerShape(20.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = DangerRed,
                        contentColor = Color.White
                    ),
                    elevation = ButtonDefaults.buttonElevation(defaultElevation = 2.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .background(Color.White, CircleShape)
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Text(
                            text = "Stop Screen Mirroring",
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            } else {
                Button(
                    onClick = onStartMirroring,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(54.dp),
                    shape = RoundedCornerShape(20.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Color.Black,
                        contentColor = Color.White
                    ),
                    elevation = ButtonDefaults.buttonElevation(defaultElevation = 2.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = Icons.Default.PlayArrow,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Text(
                            text = "Start Screen Mirroring",
                            fontSize = 16.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            }

            Spacer(modifier = Modifier.height(10.dp))

            // Persistent Disconnect Button with explicit WindowInsets navigation bars padding
            TextButton(
                onClick = onDisconnect,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp),
                shape = RoundedCornerShape(16.dp)
            ) {
                Text(
                    text = "Disconnect",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    color = TextSecondary
                )
            }

            // CRITICAL: WindowInsets navigationBars padding + 32dp clearance
            Spacer(modifier = Modifier.height(32.dp))
            Spacer(modifier = Modifier.windowInsetsPadding(WindowInsets.navigationBars))
        }
    }
}

// =============================================================================
// CRITICAL FIX: Find My Phone High-Priority Animated Overlay
// =============================================================================

@Composable
fun FindMyPhoneOverlay(
    isPhoneRinging: Boolean,
    onStopRinging: () -> Unit,
    modifier: Modifier = Modifier
) {
    AnimatedVisibility(
        visible = isPhoneRinging,
        enter = fadeIn(animationSpec = tween(300)) + slideInVertically(
            animationSpec = tween(350, easing = FastOutSlowInEasing),
            initialOffsetY = { -it }
        ),
        exit = fadeOut(animationSpec = tween(250)) + slideOutVertically(
            animationSpec = tween(300, easing = FastOutSlowInEasing),
            targetOffsetY = { -it }
        ),
        modifier = modifier
    ) {
        val infiniteTransition = rememberInfiniteTransition(label = "RingingPulse")
        val pulseScale by infiniteTransition.animateFloat(
            initialValue = 1f,
            targetValue = 1.08f,
            animationSpec = infiniteRepeatable(
                animation = tween(400, easing = LinearEasing),
                repeatMode = RepeatMode.Reverse
            ),
            label = "AlarmScale"
        )

        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(16.dp),
            shape = RoundedCornerShape(24.dp),
            color = Color(0xFFFFF0F0),
            border = BorderStroke(1.5.dp, DangerRed.copy(alpha = 0.5f)),
            shadowElevation = 16.dp
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center
                ) {
                    Box(
                        modifier = Modifier
                            .scale(pulseScale)
                            .size(42.dp)
                            .clip(CircleShape)
                            .background(DangerRed.copy(alpha = 0.15f)),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(text = "🔔", fontSize = 22.sp)
                    }
                    Spacer(modifier = Modifier.width(12.dp))
                    Column {
                        Text(
                            text = "Find My Phone Alarm Active",
                            fontSize = 16.sp,
                            fontWeight = FontWeight.Bold,
                            color = DangerRed
                        )
                        Text(
                            text = "Ringing at maximum volume from Mac",
                            fontSize = 12.sp,
                            color = TextSecondary
                        )
                    }
                }

                Spacer(modifier = Modifier.height(16.dp))

                Button(
                    onClick = onStopRinging,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(52.dp),
                    shape = RoundedCornerShape(16.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = DangerRed,
                        contentColor = Color.White
                    ),
                    elevation = ButtonDefaults.buttonElevation(defaultElevation = 4.dp)
                ) {
                    Text(
                        text = "Stop Ringing",
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold
                    )
                }
            }
        }
    }
}

// =============================================================================
// SPECIALIZED WIDGET CARDS
// =============================================================================

@Composable
private fun ClipboardWidgetCard(
    isActive: Boolean,
    isRecentlySynced: Boolean,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier.height(108.dp),
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            AppleClipboardIcon(
                tint = if (isRecentlySynced) ActiveGreen else AccentBlue,
                modifier = Modifier.size(26.dp)
            )

            Column {
                Text(
                    text = "Clipboard",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(2.dp))
                Text(
                    text = if (isRecentlySynced) "Synced Just Now!" else if (isActive) "Auto-Sync Ready" else "Disabled",
                    fontSize = 12.sp,
                    color = if (isRecentlySynced) ActiveGreen else TextSecondary,
                    fontWeight = FontWeight.Normal
                )
            }
        }
    }
}

@Composable
private fun CallQuickReplyWidgetCard(
    isPermissionGranted: Boolean,
    onGrantClicked: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier.height(108.dp),
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Icon(
                imageVector = Icons.Default.Phone,
                contentDescription = null,
                tint = if (isPermissionGranted) ActiveGreen else WarningAmber,
                modifier = Modifier.size(26.dp)
            )

            Column {
                Text(
                    text = "Calls & SMS",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(2.dp))
                if (isPermissionGranted) {
                    Text(
                        text = "Quick Reply Active",
                        fontSize = 12.sp,
                        color = TextSecondary,
                        fontWeight = FontWeight.Normal
                    )
                } else {
                    Text(
                        text = "Grant Permissions",
                        fontSize = 12.sp,
                        color = WarningAmber,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.clickable(onClick = onGrantClicked)
                    )
                }
            }
        }
    }
}

@Composable
private fun ScreenMirrorWidgetCard(
    isMirroringActive: Boolean,
    isTouchInjectionEnabled: Boolean,
    onOpenSettings: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier.height(108.dp),
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            AppleMirroringIcon(
                tint = if (isMirroringActive) ActiveGreen else AccentBlue,
                modifier = Modifier.size(26.dp)
            )

            Column {
                Text(
                    text = "Screen Mirror",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(2.dp))
                if (isMirroringActive) {
                    Text(
                        text = "Mirroring Live",
                        fontSize = 12.sp,
                        color = ActiveGreen,
                        fontWeight = FontWeight.SemiBold
                    )
                } else if (!isTouchInjectionEnabled) {
                    Text(
                        text = "Enable Touch Control",
                        fontSize = 12.sp,
                        color = WarningAmber,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.clickable(onClick = onOpenSettings)
                    )
                } else {
                    Text(
                        text = "Touch Ready",
                        fontSize = 12.sp,
                        color = TextSecondary,
                        fontWeight = FontWeight.Normal
                    )
                }
            }
        }
    }
}

/**
 * Frosted-glass style 2x2 widget card with soft shadows.
 */
@Composable
private fun FeatureWidgetCard(
    title: String,
    status: String,
    icon: ImageVector,
    isActive: Boolean,
    accentColor: Color,
    customIcon: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier
            .height(108.dp)
            .then(if (onClick != null) Modifier.clickable { onClick() } else Modifier),
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            if (customIcon != null) {
                customIcon()
            } else {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = accentColor,
                    modifier = Modifier.size(26.dp)
                )
            }

            Column {
                Text(
                    text = title,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(2.dp))
                Text(
                    text = status,
                    fontSize = 12.sp,
                    color = TextSecondary,
                    fontWeight = FontWeight.Normal
                )
            }
        }
    }
}

/**
 * Top dashboard header showing connected Mac name & macOS battery badge.
 */
@Composable
private fun ConnectedHeader(
    macName: String,
    batteryLevel: Int,
    isCharging: Boolean
) {
    Surface(
        shape = RoundedCornerShape(20.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 2.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier.padding(14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xFFF2F2F7)),
                contentAlignment = Alignment.Center
            ) {
                MacLaptopCanvasIcon(
                    modifier = Modifier.size(24.dp),
                    tint = TextPrimary
                )
            }

            Spacer(modifier = Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = macName,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Bold,
                    color = TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(modifier = Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .background(ActiveGreen, CircleShape)
                    )
                    Spacer(modifier = Modifier.width(6.dp))
                    Text(
                        text = "Connected • AES-256",
                        fontSize = 12.sp,
                        color = TextSecondary,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            // macOS Battery Percentage Pill
            AppleBatteryBadge(
                level = batteryLevel,
                isCharging = isCharging
            )
        }
    }
}

/**
 * Pixel-perfect Apple MacBook laptop vector drawn on Canvas.
 */
@Composable
fun MacLaptopCanvasIcon(
    modifier: Modifier = Modifier,
    tint: Color = TextPrimary
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height

        // Top lid (Screen)
        val lidWidth = w * 0.78f
        val lidHeight = h * 0.58f
        val lidLeft = (w - lidWidth) / 2f
        val lidTop = h * 0.12f

        drawRoundRect(
            color = tint,
            topLeft = Offset(lidLeft, lidTop),
            size = Size(lidWidth, lidHeight),
            cornerRadius = CornerRadius(3.dp.toPx(), 3.dp.toPx()),
            style = Stroke(width = 1.6.dp.toPx())
        )

        // Inner screen glass
        drawRoundRect(
            color = tint.copy(alpha = 0.12f),
            topLeft = Offset(lidLeft + 2.dp.toPx(), lidTop + 2.dp.toPx()),
            size = Size(lidWidth - 4.dp.toPx(), lidHeight - 4.dp.toPx()),
            cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx()),
            style = Fill
        )

        // Bottom base (Keyboard deck)
        val baseWidth = w * 0.94f
        val baseHeight = h * 0.12f
        val baseLeft = (w - baseWidth) / 2f
        val baseTop = lidTop + lidHeight

        drawRoundRect(
            color = tint,
            topLeft = Offset(baseLeft, baseTop),
            size = Size(baseWidth, baseHeight),
            cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx()),
            style = Fill
        )

        // Thumb notch in bottom base
        val notchWidth = w * 0.16f
        val notchHeight = baseHeight * 0.45f
        val notchLeft = (w - notchWidth) / 2f
        drawRoundRect(
            color = Color.White,
            topLeft = Offset(notchLeft, baseTop),
            size = Size(notchWidth, notchHeight),
            cornerRadius = CornerRadius(1.dp.toPx(), 1.dp.toPx()),
            style = Fill
        )
    }
}

/**
 * Canopy-style Portal Drop overlay:
 * - Frosted backdrop while background blurs.
 * - Floating thumbnail card that can be dragged toward the Mac (or tapped to beam).
 * - Warm yellow/gold rounded pill at the bottom indicating active portal state.
 */
@Composable
fun PortalDropOverlay(
    uri: Uri?,
    fileName: String,
    macName: String,
    isSending: Boolean,
    onBeam: () -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var previewBitmap by remember(uri) { mutableStateOf<ImageBitmap?>(null) }
    val offsetX = remember(uri) { Animatable(0f) }
    val offsetY = remember(uri) { Animatable(0f) }
    var isDragging by remember(uri) { mutableStateOf(false) }

    LaunchedEffect(uri) {
        previewBitmap = null
        if (uri != null) {
            previewBitmap = withContext(Dispatchers.IO) {
                try {
                    val mime = context.contentResolver.getType(uri) ?: ""
                    if (mime.startsWith("image/")) {
                        context.contentResolver.openInputStream(uri)?.use { stream ->
                            val opts = BitmapFactory.Options().apply { inSampleSize = 2 }
                            BitmapFactory.decodeStream(stream, null, opts)?.asImageBitmap()
                        }
                    } else {
                        null
                    }
                } catch (_: Throwable) {
                    null
                }
            }
        }
    }

    val cardScale = remember(uri) { Animatable(1f) }
    val glowPulseTransition = rememberInfiniteTransition(label = "portalGlow")
    val glowWave by glowPulseTransition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(2200, easing = LinearEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "glowWave"
    )

    LaunchedEffect(isSending) {
        if (isSending) {
            launch { offsetX.animateTo(-750f, tween(380, easing = FastOutSlowInEasing)) }
            launch { offsetY.animateTo(-90f, tween(380, easing = FastOutSlowInEasing)) }
            launch { cardScale.animateTo(0.42f, tween(380, easing = FastOutSlowInEasing)) }
        }
    }

    val dragDistance = hypot(offsetX.value.toDouble(), offsetY.value.toDouble()).toFloat()
    val isArmed = dragDistance > 140f

    AnimatedVisibility(
        visible = uri != null,
        enter = fadeIn(tween(240)),
        exit = fadeOut(tween(200)),
        modifier = modifier.fillMaxSize()
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.35f))
        ) {
            // Iridescent Mac-style left-edge aura glow (matching Mac's right-edge aura)
            Canvas(modifier = Modifier.fillMaxSize()) {
                val w = size.width
                val h = size.height
                val centerY = h * (0.48f + 0.04f * glowWave)
                val peakBoost = when {
                    isSending -> 1.0f
                    isArmed -> 0.92f
                    isDragging -> 0.80f
                    else -> 0.65f + 0.12f * glowWave
                }
                val radius = w * (0.68f + 0.12f * peakBoost)

                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(
                            Color(0xFFFF9B54).copy(alpha = 0.68f * peakBoost),
                            Color(0xFFFF4D8D).copy(alpha = 0.52f * peakBoost),
                            Color(0xFF4CD6FF).copy(alpha = 0.38f * peakBoost),
                            Color(0xFFFFD166).copy(alpha = 0.22f * peakBoost),
                            Color.Transparent
                        ),
                        center = Offset(0f, centerY),
                        radius = radius
                    ),
                    radius = radius,
                    center = Offset(0f, centerY)
                )

                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(
                            Color.White.copy(alpha = 0.88f * peakBoost),
                            Color(0xFFFFD9B8).copy(alpha = 0.58f * peakBoost),
                            Color(0xFF9BE7FF).copy(alpha = 0.32f * peakBoost),
                            Color.Transparent
                        ),
                        center = Offset(0f, centerY),
                        radius = radius * 0.42f
                    ),
                    radius = radius * 0.42f,
                    center = Offset(0f, centerY)
                )
            }

            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(WindowInsets.navigationBars)
                    .padding(horizontal = 24.dp, vertical = 28.dp)
            ) {
                // Top bar: Cancel
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .statusBarsPadding()
                        .align(Alignment.TopCenter),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "Portal to $macName",
                        color = Color.White,
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                    TextButton(onClick = onCancel) {
                        Text(
                            text = "Cancel",
                            color = Color.White.copy(alpha = 0.9f),
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Medium
                        )
                    }
                }

                // Center draggable item card
                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .offset { IntOffset(offsetX.value.roundToInt(), offsetY.value.roundToInt()) }
                        .scale((if (isDragging) 1.07f else 1.0f) * cardScale.value)
                        .pointerInput(uri) {
                            detectDragGestures(
                                onDragStart = { isDragging = true },
                                onDragCancel = {
                                    isDragging = false
                                    scope.launch {
                                        launch { offsetX.animateTo(0f, spring(stiffness = Spring.StiffnessMedium)) }
                                        launch { offsetY.animateTo(0f, spring(stiffness = Spring.StiffnessMedium)) }
                                    }
                                },
                                onDragEnd = {
                                    isDragging = false
                                    val dist = hypot(offsetX.value.toDouble(), offsetY.value.toDouble())
                                    if (dist > 140.0) {
                                        onBeam()
                                    } else {
                                        scope.launch {
                                            launch { offsetX.animateTo(0f, spring(stiffness = Spring.StiffnessMedium)) }
                                            launch { offsetY.animateTo(0f, spring(stiffness = Spring.StiffnessMedium)) }
                                        }
                                    }
                                },
                                onDrag = { change, dragAmount ->
                                    change.consume()
                                    scope.launch {
                                        offsetX.snapTo(offsetX.value + dragAmount.x)
                                        offsetY.snapTo(offsetY.value + dragAmount.y)
                                    }
                                }
                            )
                        },
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                Surface(
                    shape = RoundedCornerShape(24.dp),
                    color = Color.White,
                    border = BorderStroke(
                        width = if (isArmed) 3.dp else 1.dp,
                        brush = if (isArmed) {
                            Brush.linearGradient(
                                listOf(
                                    Color(0xFFFF7A38),
                                    Color(0xFFFF4094),
                                    Color(0xFF38B6FF),
                                    Color(0xFFFFD147)
                                )
                            )
                        } else {
                            Brush.linearGradient(listOf(Color.White.copy(alpha = 0.5f), Color.White.copy(alpha = 0.2f)))
                        }
                    ),
                    shadowElevation = if (isDragging) 20.dp else 10.dp
                ) {
                    if (previewBitmap != null) {
                        Image(
                            bitmap = previewBitmap!!,
                            contentDescription = fileName,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .size(190.dp)
                                .clip(RoundedCornerShape(22.dp))
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .size(170.dp)
                                .background(Color(0xFF1C1C1E)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(
                                imageVector = Icons.Default.Share,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(48.dp)
                            )
                        }
                    }
                }

                Spacer(modifier = Modifier.height(12.dp))

                Text(
                    text = fileName,
                    color = Color.White,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(horizontal = 16.dp)
                )
            }

            // Bottom warm yellow/gold rounded pill (Canopy style)
            Surface(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .clickable(enabled = !isSending) { onBeam() },
                shape = RoundedCornerShape(28.dp),
                color = if (isArmed) Color(0xFFFFD60A) else Color(0xFFFFCC00),
                shadowElevation = 8.dp
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 20.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = when {
                            isSending -> "Sent to $macName!"
                            isArmed -> "Release to launch into $macName!"
                            else -> "Drag anywhere or tap here to beam to $macName"
                        },
                        color = Color(0xFF1D1D1F),
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        textAlign = TextAlign.Center
                    )
                }
            }
            }
        }
    }
}

@Composable
private fun AirLinkAccountPill(onClick: () -> Unit) {
    val context = LocalContext.current
    val fingerprint = AirLinkAccountManager.getAccountFingerprint(context)
    val isLinked = fingerprint != null

    Surface(
        modifier = Modifier.clickable { onClick() },
        shape = RoundedCornerShape(50),
        color = if (isLinked) ActiveGreen.copy(alpha = 0.12f) else AccentBlue.copy(alpha = 0.10f),
        border = BorderStroke(
            1.dp,
            if (isLinked) ActiveGreen.copy(alpha = 0.30f) else AccentBlue.copy(alpha = 0.25f)
        )
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp)
        ) {
            Icon(
                imageVector = Icons.Default.Lock,
                contentDescription = null,
                tint = if (isLinked) ActiveGreen else AccentBlue,
                modifier = Modifier.size(12.dp)
            )
            Text(
                text = if (isLinked) "${fingerprint!!.take(7)} • E2EE" else "AirLink Account",
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (isLinked) ActiveGreen else AccentBlue,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun AirLinkAccountDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    var fingerprint by remember { mutableStateOf(AirLinkAccountManager.getAccountFingerprint(context)) }
    var accountName by remember { mutableStateOf(AirLinkAccountManager.getAccountName(context)) }
    var accountUsername by remember { mutableStateOf(AirLinkAccountManager.getAccountUsername(context)) }
    var displayNameInput by remember { mutableStateOf(accountName) }
    var usernameInput by remember { mutableStateOf("") }
    var passwordInput by remember { mutableStateOf("") }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(
                    imageVector = Icons.Default.Lock,
                    contentDescription = null,
                    tint = AccentBlue,
                    modifier = Modifier.size(20.dp)
                )
                Text(
                    text = "AirLink Account",
                    fontWeight = FontWeight.Bold,
                    fontSize = 18.sp
                )
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = if (fingerprint != null) {
                        "$accountName ($accountUsername)\n$fingerprint • Room-isolated on Wi-Fi"
                    } else {
                        "Sign in with the same Username & Password as your Mac."
                    },
                    fontSize = 13.sp,
                    color = TextSecondary
                )

                OutlinedTextField(
                    value = displayNameInput,
                    onValueChange = { displayNameInput = it },
                    label = { Text("Device Display Name") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )

                OutlinedTextField(
                    value = usernameInput,
                    onValueChange = { usernameInput = it },
                    label = { Text("Username or Email") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )

                OutlinedTextField(
                    value = passwordInput,
                    onValueChange = { passwordInput = it },
                    label = { Text("Password") },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth()
                )

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = {
                            AirLinkAccountManager.authenticateBiometrics(
                                context = context,
                                title = "AirLink Account",
                                subtitle = "Verify biometrics to sign in"
                            ) { ok ->
                                if (ok && AirLinkAccountManager.signInOrCreateAccount(context, displayNameInput, usernameInput, passwordInput)) {
                                    fingerprint = AirLinkAccountManager.getAccountFingerprint(context)
                                    accountName = AirLinkAccountManager.getAccountName(context)
                                    accountUsername = AirLinkAccountManager.getAccountUsername(context)
                                    passwordInput = ""
                                    statusMessage = "Signed in as $accountName!"
                                } else {
                                    statusMessage = if (!ok) "Biometric cancelled" else "Enter username & password"
                                }
                            }
                        },
                        enabled = usernameInput.isNotBlank() && passwordInput.isNotBlank()
                    ) {
                        Text("Switch / Sign In")
                    }

                    if (fingerprint != null) {
                        TextButton(
                            onClick = {
                                AirLinkAccountManager.clearAccount(context)
                                fingerprint = null
                                statusMessage = "Signed out"
                            }
                        ) {
                            Text("Sign Out", color = DangerRed)
                        }
                    }
                }

                if (statusMessage != null) {
                    Text(
                        text = statusMessage!!,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        color = if (statusMessage!!.contains("Signed in")) ActiveGreen else DangerRed
                    )
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Done")
            }
        }
    )
}

/**
 * Apple-style Biometric Lock Screen shown on app open when an account is present.
 */
@Composable
fun AirLinkLockScreen(
    onUnlocked: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val accountName = AirLinkAccountManager.getAccountName(context)
    val username = AirLinkAccountManager.getAccountUsername(context)
    var lockError by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(CanvasBg)
            .statusBarsPadding()
            .windowInsetsPadding(WindowInsets.navigationBars)
            .padding(horizontal = 32.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .clip(RoundedCornerShape(20.dp))
                .background(AccentBlue.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = Icons.Default.Lock,
                contentDescription = null,
                tint = AccentBlue,
                modifier = Modifier.size(34.dp)
            )
        }

        Spacer(modifier = Modifier.height(20.dp))

        Text(
            text = "AirLink Locked",
            fontSize = 28.sp,
            fontWeight = FontWeight.Bold,
            color = TextPrimary
        )
        Spacer(modifier = Modifier.height(6.dp))
        Text(
            text = "$accountName ($username)",
            fontSize = 14.sp,
            color = TextSecondary,
            textAlign = TextAlign.Center
        )

        if (lockError != null) {
            Spacer(modifier = Modifier.height(10.dp))
            Text(text = lockError!!, fontSize = 12.sp, color = DangerRed)
        }

        Spacer(modifier = Modifier.height(32.dp))

        Button(
            onClick = {
                AirLinkAccountManager.authenticateBiometrics(
                    context = context,
                    title = "Unlock AirLink",
                    subtitle = "Verify biometrics to connect"
                ) { ok ->
                    if (ok) {
                        lockError = null
                        onUnlocked()
                    } else {
                        lockError = "Biometric verification required"
                    }
                }
            },
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp),
            shape = RoundedCornerShape(16.dp),
            colors = ButtonDefaults.buttonColors(
                containerColor = AccentBlue,
                contentColor = Color.White
            )
        ) {
            Text(
                text = "Unlock with Biometrics",
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold
            )
        }
    }
}

/**
 * Apple-style first-time Welcome screen with Create Account / Sign In choice.
 */
@Composable
fun AirLinkWelcomeScreen(
    onContinue: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    var authMode by remember { mutableStateOf<String?>(null) } // "create" or "signin"
    var displayNameInput by remember { mutableStateOf(android.os.Build.MODEL) }
    var usernameInput by remember { mutableStateOf("") }
    var passwordInput by remember { mutableStateOf("") }
    var errorText by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(CanvasBg)
            .statusBarsPadding()
            .windowInsetsPadding(WindowInsets.navigationBars)
            .padding(horizontal = 32.dp, vertical = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Spacer(modifier = Modifier.height(20.dp))

        Box(
            modifier = Modifier
                .size(64.dp)
                .clip(RoundedCornerShape(18.dp))
                .background(AccentBlue.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = Icons.Default.Lock,
                contentDescription = null,
                tint = AccentBlue,
                modifier = Modifier.size(30.dp)
            )
        }

        Spacer(modifier = Modifier.height(16.dp))

        Text(
            text = when (authMode) {
                "create" -> "Create AirLink\nAccount"
                "signin" -> "Sign In to\nAirLink"
                else -> "Welcome to\nAirLink"
            },
            fontSize = 32.sp,
            lineHeight = 38.sp,
            fontWeight = FontWeight.Bold,
            color = TextPrimary,
            textAlign = TextAlign.Center,
            letterSpacing = (-0.8).sp
        )

        Spacer(modifier = Modifier.height(24.dp))

        if (authMode == null) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(20.dp)
            ) {
                WelcomeFeatureRow(
                    icon = Icons.Default.Lock,
                    tint = AccentBlue,
                    title = "Private AirLink Account",
                    description = "Use the same Username & Password on Mac and Android — zero cloud servers."
                )
                WelcomeFeatureRow(
                    icon = Icons.Default.Share,
                    tint = Color(0xFF5856D6),
                    title = "Seamless Continuity",
                    description = "OTP auto-copy, Portal Drop, Image Clipboard, Now Playing & Link Handoff."
                )
                WelcomeFeatureRow(
                    icon = Icons.Default.Check,
                    tint = ActiveGreen,
                    title = "Biometric & Room Security",
                    description = "Only your Macs are visible on Wi-Fi and require biometrics to pair."
                )
            }

            Spacer(modifier = Modifier.weight(1f))

            Button(
                onClick = { authMode = "create" },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp),
                shape = RoundedCornerShape(16.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = AccentBlue,
                    contentColor = Color.White
                )
            ) {
                Text("Create Account", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            }

            Spacer(modifier = Modifier.height(10.dp))

            TextButton(
                onClick = { authMode = "signin" },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(48.dp)
            ) {
                Text("Sign In to Existing Account", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = AccentBlue)
            }
        } else {
            OutlinedTextField(
                value = displayNameInput,
                onValueChange = { displayNameInput = it },
                label = { Text("Device Display Name (e.g. Hardik's Phone)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )

            Spacer(modifier = Modifier.height(10.dp))

            OutlinedTextField(
                value = usernameInput,
                onValueChange = { usernameInput = it },
                label = { Text("Username or Email (same as Mac)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )

            Spacer(modifier = Modifier.height(10.dp))

            OutlinedTextField(
                value = passwordInput,
                onValueChange = { passwordInput = it },
                label = { Text("Password") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                modifier = Modifier.fillMaxWidth()
            )

            if (errorText != null) {
                Spacer(modifier = Modifier.height(8.dp))
                Text(
                    text = errorText!!,
                    color = DangerRed,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium
                )
            }

            Spacer(modifier = Modifier.weight(1f))

            Button(
                onClick = {
                    if (usernameInput.isBlank() || passwordInput.isBlank()) {
                        errorText = "Enter Username & Password"
                        return@Button
                    }
                    AirLinkAccountManager.authenticateBiometrics(
                        context = context,
                        title = if (authMode == "create") "Create AirLink Account" else "Sign In to AirLink",
                        subtitle = "Confirm with Biometrics"
                    ) { ok ->
                        if (ok && AirLinkAccountManager.signInOrCreateAccount(context, displayNameInput, usernameInput, passwordInput)) {
                            errorText = null
                            onContinue()
                        } else {
                            errorText = if (!ok) "Biometric verification required" else "Could not sign in"
                        }
                    }
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp),
                shape = RoundedCornerShape(16.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = AccentBlue,
                    contentColor = Color.White
                )
            ) {
                Text(
                    text = if (authMode == "create") "Create with Biometrics" else "Sign In with Biometrics",
                    fontSize = 16.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }

            Spacer(modifier = Modifier.height(6.dp))

            TextButton(onClick = {
                errorText = null
                authMode = null
            }) {
                Text("Back", fontSize = 14.sp, color = TextSecondary)
            }
        }

        Spacer(modifier = Modifier.height(8.dp))
    }
}

@Composable
private fun WelcomeFeatureRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    description: String
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Box(
            modifier = Modifier
                .size(42.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(tint.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = tint,
                modifier = Modifier.size(22.dp)
            )
        }

        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = TextPrimary
            )
            Spacer(modifier = Modifier.height(2.dp))
            Text(
                text = description,
                fontSize = 13.sp,
                lineHeight = 18.sp,
                color = TextSecondary
            )
        }
    }
}

/**
 * Apple SF-Symbol style Clipboard icon.
 */
@Composable
private fun AppleClipboardIcon(
    tint: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stroke = 1.7.dp.toPx()

        // Clipboard board
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.20f, h * 0.18f),
            size = Size(w * 0.60f, h * 0.72f),
            cornerRadius = CornerRadius(2.5.dp.toPx(), 2.5.dp.toPx()),
            style = Stroke(width = stroke, cap = StrokeCap.Round, join = StrokeJoin.Round)
        )
        // Top clip
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.35f, h * 0.10f),
            size = Size(w * 0.30f, h * 0.14f),
            cornerRadius = CornerRadius(1.5.dp.toPx(), 1.5.dp.toPx()),
            style = Fill
        )
        // Text lines
        drawLine(
            color = tint,
            start = Offset(w * 0.33f, h * 0.44f),
            end = Offset(w * 0.67f, h * 0.44f),
            strokeWidth = stroke,
            cap = StrokeCap.Round
        )
        drawLine(
            color = tint,
            start = Offset(w * 0.33f, h * 0.62f),
            end = Offset(w * 0.58f, h * 0.62f),
            strokeWidth = stroke,
            cap = StrokeCap.Round
        )
    }
}

/**
 * Apple AirDrop / Beam concentric waves icon.
 */
@Composable
private fun AppleAirDropIcon(
    tint: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stroke = 1.7.dp.toPx()
        val cx = w * 0.5f
        val cy = h * 0.56f

        // Outer arc
        drawArc(
            color = tint,
            startAngle = 140f,
            sweepAngle = 260f,
            useCenter = false,
            topLeft = Offset(cx - w * 0.40f, cy - h * 0.40f),
            size = Size(w * 0.80f, h * 0.80f),
            style = Stroke(width = stroke, cap = StrokeCap.Round)
        )
        // Middle arc
        drawArc(
            color = tint,
            startAngle = 140f,
            sweepAngle = 260f,
            useCenter = false,
            topLeft = Offset(cx - w * 0.25f, cy - h * 0.25f),
            size = Size(w * 0.50f, h * 0.50f),
            style = Stroke(width = stroke, cap = StrokeCap.Round)
        )
        // Center dot
        drawCircle(
            color = tint,
            radius = 2.dp.toPx(),
            center = Offset(cx, cy)
        )
    }
}

/**
 * Apple Screen Mirroring (overlapping display rectangles) icon.
 */
@Composable
private fun AppleMirroringIcon(
    tint: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stroke = 1.7.dp.toPx()
        val radius = CornerRadius(2.dp.toPx(), 2.dp.toPx())

        // Back display
        drawRoundRect(
            color = tint.copy(alpha = 0.7f),
            topLeft = Offset(w * 0.12f, h * 0.16f),
            size = Size(w * 0.56f, h * 0.46f),
            cornerRadius = radius,
            style = Stroke(width = stroke)
        )
        // Front display
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.32f, h * 0.38f),
            size = Size(w * 0.56f, h * 0.46f),
            cornerRadius = radius,
            style = Stroke(width = stroke)
        )
    }
}

@Composable
private fun CompactStatusPillCard(
    title: String,
    accentColor: Color,
    iconContent: @Composable () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(14.dp),
        color = CardBg,
        border = BorderStroke(1.dp, CardBorder),
        shadowElevation = 1.dp
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(26.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(accentColor.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center
            ) {
                iconContent()
            }
            Text(
                text = title,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = TextPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun AppleCameraIcon(
    tint: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        // Camera body
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.10f, h * 0.24f),
            size = Size(w * 0.56f, h * 0.52f),
            cornerRadius = CornerRadius(2.dp.toPx(), 2.dp.toPx()),
            style = Fill
        )
        // Lens triangle
        val path = androidx.compose.ui.graphics.Path().apply {
            moveTo(w * 0.68f, h * 0.42f)
            lineTo(w * 0.90f, h * 0.26f)
            lineTo(w * 0.90f, h * 0.74f)
            lineTo(w * 0.68f, h * 0.58f)
            close()
        }
        drawPath(path = path, color = tint)
    }
}

@Composable
private fun AppleMusicNoteIcon(
    tint: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val stroke = 1.8.dp.toPx()
        // Stem
        drawLine(
            color = tint,
            start = Offset(w * 0.58f, h * 0.18f),
            end = Offset(w * 0.58f, h * 0.74f),
            strokeWidth = stroke,
            cap = StrokeCap.Round
        )
        // Flag
        drawLine(
            color = tint,
            start = Offset(w * 0.58f, h * 0.18f),
            end = Offset(w * 0.80f, h * 0.30f),
            strokeWidth = stroke,
            cap = StrokeCap.Round
        )
        // Note head
        drawOval(
            color = tint,
            topLeft = Offset(w * 0.28f, h * 0.62f),
            size = Size(w * 0.34f, h * 0.24f)
        )
    }
}
