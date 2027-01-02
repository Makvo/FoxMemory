package com.ming.foxmemory

import android.app.Activity
import android.app.DatePickerDialog
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.nio.ByteBuffer
import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.os.Build
import android.util.LruCache
import android.widget.ImageView
import android.media.MediaPlayer
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import android.os.Bundle
import android.view.WindowManager
import android.widget.VideoView
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Sort
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.ViewList
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

private data class ThemePreset(
    val id: String,
    val name: String,
    val subtitle: String,
    val bgHex: String,
    val bubbleHex: String,
    val textHex: String,
    val accentHex: String,
    val schemeRaw: String // "system" | "light" | "dark"
)

private data class ThemeSwatch(val label: String, val hex: String, val previewColor: Color)

private object ThemePalette {
    val presets = listOf(
        ThemePreset("system", "系统默认", "跟随深浅模式", "default", "#007AFF", "auto", "#007AFF", "system"),
        ThemePreset("wechat", "经典绿", "清爽浅底绿泡", "#F5F5F7", "#07C160", "#111111", "#07C160", "light"),
        ThemePreset("ocean", "海雾清蓝", "宁静青蓝阅读", "#E8F1F2", "#0A4D8C", "#1A365D", "#0A4D8C", "light"),
        ThemePreset("paper", "暖纸书卷", "柔和象牙护眼", "#FBF8F1", "#4A3426", "#2C2C2E", "#8C5A3C", "light"),
        ThemePreset("mint", "薄荷森绿", "轻盈自然色调", "#EDF4F0", "#1E4631", "#1E4631", "#2B7A54", "light"),
        ThemePreset("sakura", "樱花粉黛", "温柔玫瑰氛围", "#FCEFF2", "#FF2D55", "#2C2C2E", "#FF2D55", "light"),
        ThemePreset("slate", "深空石板", "低对比度暗色", "#2C2F36", "#007AFF", "#F5F5F7", "#4A9EFF", "dark"),
        ThemePreset("midnight", "午夜曜黑", "沉浸深紫夜景", "#1C1C1E", "#5856D6", "#F2EFE9", "#7A78F0", "dark")
    )
    val backgrounds = listOf(
        ThemeSwatch("系统", "default", Color(0xFFF2F2F7)),
        ThemeSwatch("纯白", "#FFFFFF", Color(0xFFFFFFFF)),
        ThemeSwatch("象牙", "#FBF8F1", Color(0xFFFBF8F1)),
        ThemeSwatch("浅灰", "#F5F5F7", Color(0xFFF5F5F7)),
        ThemeSwatch("暖米", "#F8F4EC", Color(0xFFF8F4EC)),
        ThemeSwatch("杏仁", "#F3EAE0", Color(0xFFF3EAE0)),
        ThemeSwatch("薄荷", "#EDF4F0", Color(0xFFEDF4F0)),
        ThemeSwatch("海雾", "#E8F1F2", Color(0xFFE8F1F2)),
        ThemeSwatch("雾蓝", "#EEF3FB", Color(0xFFEEF3FB)),
        ThemeSwatch("冰蓝", "#E6EEFA", Color(0xFFE6EEFA)),
        ThemeSwatch("淡紫", "#F5EFFA", Color(0xFFF5EFFA)),
        ThemeSwatch("樱粉", "#FCEFF2", Color(0xFFFCEFF2)),
        ThemeSwatch("石板", "#2C2F36", Color(0xFF2C2F36)),
        ThemeSwatch("深灰", "#1C1C1E", Color(0xFF1C1C1E)),
        ThemeSwatch("纯黑", "#0B0B0D", Color(0xFF0B0B0D))
    )

    val texts = listOf(
        ThemeSwatch("自动", "auto", Color(0xFF111111)),
        ThemeSwatch("曜黑", "#111111", Color(0xFF111111)),
        ThemeSwatch("深炭", "#2C2C2E", Color(0xFF2C2C2E)),
        ThemeSwatch("石板灰", "#48484A", Color(0xFF48484A)),
        ThemeSwatch("中灰", "#6E6E73", Color(0xFF6E6E73)),
        ThemeSwatch("纯白", "#FFFFFF", Color(0xFFFFFFFF)),
        ThemeSwatch("象牙白", "#F2EFE9", Color(0xFFF2EFE9)),
        ThemeSwatch("海蓝", "#1A365D", Color(0xFF1A365D)),
        ThemeSwatch("墨绿", "#1E4631", Color(0xFF1E4631)),
        ThemeSwatch("暖棕", "#4A3426", Color(0xFF4A3426))
    )

    val bubbles = listOf(
        ThemeSwatch("纯白", "#FFFFFF", Color(0xFFFFFFFF)),
        ThemeSwatch("浅灰", "#F2F2F7", Color(0xFFF2F2F7)),
        ThemeSwatch("奶油", "#FFF3D6", Color(0xFFFFF3D6)),
        ThemeSwatch("经典蓝", "#007AFF", Color(0xFF007AFF)),
        ThemeSwatch("深海蓝", "#0A4D8C", Color(0xFF0A4D8C)),
        ThemeSwatch("翡翠绿", "#07C160", Color(0xFF07C160)),
        ThemeSwatch("翠绿", "#34C759", Color(0xFF34C759)),
        ThemeSwatch("青柠", "#65C466", Color(0xFF65C466)),
        ThemeSwatch("晴青", "#00B8D9", Color(0xFF00B8D9)),
        ThemeSwatch("靛紫", "#5856D6", Color(0xFF5856D6)),
        ThemeSwatch("兰紫", "#AF52DE", Color(0xFFAF52DE)),
        ThemeSwatch("玫瑰", "#FF2D55", Color(0xFFFF2D55)),
        ThemeSwatch("珊瑚", "#FF6B57", Color(0xFFFF6B57)),
        ThemeSwatch("琥珀", "#FF9500", Color(0xFFFF9500)),
        ThemeSwatch("石墨", "#3A3A3C", Color(0xFF3A3A3C))
    )

    fun isLightColor(color: Color): Boolean = color.luminance() > 0.55f
}

private fun parseHexColor(hex: String): Color? {
    val clean = hex.trim().removePrefix("#")
    if (clean.length != 6 && clean.length != 8) return null
    return try {
        val value = clean.toLong(16)
        if (clean.length == 6) Color((0xFF000000L or value).toInt())
        else Color(value.toInt())
    } catch (_: Exception) {
        null
    }
}

private val GB2312_CHARSET = java.nio.charset.Charset.forName("GB2312")
private val GB2312_PINYIN_BOUNDS = intArrayOf(
    45217, 45253, 45761, 46318, 46826, 47010, 47297, 47614,
    48119, 49062, 49324, 49896, 50371, 50614, 50622, 50906,
    51387, 51446, 52218, 52698, 52980, 53689, 54481
)
private val GB2312_PINYIN_LETTERS = "abcdefghjklmnopqrstwxyz"
private val pinyinInitialsCache = java.util.concurrent.ConcurrentHashMap<String, String>()

private fun contactPinyinInitials(text: String): String {
    if (text.isEmpty()) return ""
    pinyinInitialsCache[text]?.let { return it }
    val sb = StringBuilder(text.length)
    for (ch in text) {
        when {
            ch in 'a'..'z' || ch in '0'..'9' -> sb.append(ch)
            ch in 'A'..'Z' -> sb.append(ch.lowercaseChar())
            ch.code in 0x4E00..0x9FFF -> {
                val bytes = ch.toString().toByteArray(GB2312_CHARSET)
                if (bytes.size == 2) {
                    val code = ((bytes[0].toInt() and 0xFF) shl 8) or (bytes[1].toInt() and 0xFF)
                    if (code in 45217..55289) {
                        var idx = GB2312_PINYIN_BOUNDS.size - 1
                        while (idx > 0 && code < GB2312_PINYIN_BOUNDS[idx]) {
                            idx--
                        }
                        sb.append(GB2312_PINYIN_LETTERS[idx])
                    }
                }
            }
        }
    }
    val res = sb.toString()
    if (pinyinInitialsCache.size > 4096) {
        pinyinInitialsCache.clear()
    }
    pinyinInitialsCache[text] = res
    return res
}

private fun matchesContactQuery(session: ChatSession, terms: List<String>): Boolean {
    if (terms.isEmpty()) return true
    val initials = contactPinyinInitials(session.title)
    val hay = "${session.title}\n${session.username}\n$initials".lowercase()
    return terms.all { hay.contains(it) }
}

class MainActivity : ComponentActivity() {
    private lateinit var dbManager: DatabaseManager

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        dbManager = DatabaseManager(applicationContext)
        dbManager.openIfAvailable()

        setContent {
            FoxMemoryApp(dbManager)
        }
    }

    override fun onDestroy() {
        dbManager.close()
        super.onDestroy()
    }
}

@Composable
private fun FoxMemoryApp(db: DatabaseManager) {
    var refreshKey by remember { mutableIntStateOf(0) }
    var isLoaded by remember(refreshKey) { mutableStateOf(db.isLoaded) }
    var needsUnlock by remember(refreshKey) { mutableStateOf(db.needsUnlock) }
    var sessions by remember(refreshKey) { mutableStateOf(db.sessions) }
    var fontScale by remember { mutableFloatStateOf(db.fontScale) }
    var showListPreview by remember { mutableStateOf(db.showListPreview) }
    var showListDividers by remember { mutableStateOf(db.showListDividers) }
    var uiTheme by remember { mutableStateOf(db.uiTheme) }
    var sortOption by remember { mutableStateOf(SessionSortOption.fromKey(db.sortOptionKey)) }
    var sessionStorageMap by remember(refreshKey) { mutableStateOf(db.cachedSortStorageMap) }
    var isCalculatingStorage by remember { mutableStateOf(false) }
    var bgColorHex by remember { mutableStateOf(db.bgColorHex) }
    var bubbleColorHex by remember { mutableStateOf(db.bubbleColorHex) }
    var textColorHex by remember { mutableStateOf(db.textColorHex) }
    var themePresetId by remember { mutableStateOf(db.themePresetId) }
    var accentHex by remember { mutableStateOf(db.accentHex) }
    var activeSession by remember { mutableStateOf<ChatSession?>(null) }
    var showSettings by remember { mutableStateOf(false) }
    val appScope = rememberCoroutineScope()

    val ensureStorageComputed: (Boolean) -> Unit = { force ->
        if (!isCalculatingStorage && sessions.isNotEmpty() && (force || sessionStorageMap.isEmpty())) {
            isCalculatingStorage = true
            appScope.launch {
                val computed = withContext(Dispatchers.IO) {
                    db.computeSessionStorageBytes(force = force)
                }
                sessionStorageMap = computed
                sessions = db.sessions
                isCalculatingStorage = false
            }
        }
    }

    val appContext = LocalContext.current.applicationContext
    LaunchedEffect(Unit) {
        TimeTravelModels.checkForUpdatesIfNeeded(appContext)
    }

    LaunchedEffect(refreshKey, isLoaded) {
        if (isLoaded && db.isSortIndexStale) {
            ensureStorageComputed(true)
        } else if (isLoaded && sortOption.isStorageSort && sessionStorageMap.isEmpty()) {
            ensureStorageComputed(false)
        }
    }

    val resolvedBgColor = remember(bgColorHex) {
        if (bgColorHex == "default") null else parseHexColor(bgColorHex)
    } ?: MaterialTheme.colorScheme.background

    val resolvedBubbleColor = remember(bubbleColorHex) {
        parseHexColor(bubbleColorHex) ?: Color(0xFF007AFF)
    }

    val isLightBg = remember(bgColorHex, resolvedBgColor) {
        if (bgColorHex == "default") ThemePalette.isLightColor(resolvedBgColor)
        else ThemePalette.isLightColor(parseHexColor(bgColorHex) ?: resolvedBgColor)
    }

    val resolvedPrimaryText = remember(textColorHex, bgColorHex, isLightBg) {
        if (textColorHex == "auto") {
            if (bgColorHex == "default") Color.Unspecified
            else if (isLightBg) Color(0xFF111111) else Color(0xFFF5F5F7)
        } else {
            parseHexColor(textColorHex) ?: Color(0xFF111111)
        }
    }

    val resolvedSecondaryText = remember(textColorHex, bgColorHex, isLightBg) {
        if (textColorHex == "auto") {
            if (bgColorHex == "default") Color.Unspecified
            else if (isLightBg) Color(0xFF5E6066) else Color(0xFFA1A1A6)
        } else {
            (parseHexColor(textColorHex) ?: Color(0xFF111111)).copy(alpha = 0.68f)
        }
    }

    val triggerReload: () -> Unit = {
        db.openIfAvailable()
        refreshKey++
        isLoaded = db.isLoaded
        needsUnlock = db.needsUnlock
        sessions = db.sessions
    }

    val activePreset = remember(themePresetId) { ThemePalette.presets.firstOrNull { it.id == themePresetId } }
    val resolvedAccent = remember(accentHex) { parseHexColor(accentHex) ?: Color(0xFF007AFF) }
    val appColorScheme = remember(activePreset, resolvedAccent) {
        if (activePreset?.schemeRaw == "dark") {
            darkColorScheme(primary = resolvedAccent)
        } else {
            lightColorScheme(primary = resolvedAccent)
        }
    }

    val selected = activeSession
    MaterialTheme(colorScheme = appColorScheme) {
    Surface(modifier = Modifier.fillMaxSize(), color = resolvedBgColor) {
        when {
            showSettings -> {
                BackHandler { showSettings = false }
                SettingsScreen(
                    db = db,
                    fontScale = fontScale,
                    onFontScaleChange = {
                        fontScale = it
                        db.fontScale = it
                    },
                    showListPreview = showListPreview,
                    onShowListPreviewChange = {
                        showListPreview = it
                        db.showListPreview = it
                    },
                    showListDividers = showListDividers,
                    onShowListDividersChange = {
                        showListDividers = it
                        db.showListDividers = it
                    },
                    uiTheme = uiTheme,
                    onUiThemeChange = {
                        uiTheme = it
                        db.uiTheme = it
                    },
                    bgColorHex = bgColorHex,
                    onBgColorHexChange = {
                        bgColorHex = it
                        db.bgColorHex = it
                    },
                    bubbleColorHex = bubbleColorHex,
                    onBubbleColorHexChange = {
                        bubbleColorHex = it
                        db.bubbleColorHex = it
                    },
                    textColorHex = textColorHex,
                    onTextColorHexChange = {
                        textColorHex = it
                        db.textColorHex = it
                    },
                    themePresetId = themePresetId,
                    onApplyPreset = { preset ->
                        themePresetId = preset.id
                        bgColorHex = preset.bgHex
                        bubbleColorHex = preset.bubbleHex
                        textColorHex = preset.textHex
                        accentHex = preset.accentHex
                        db.themePresetId = preset.id
                        db.bgColorHex = preset.bgHex
                        db.bubbleColorHex = preset.bubbleHex
                        db.textColorHex = preset.textHex
                        db.accentHex = preset.accentHex
                    },
                    pageBgColor = resolvedBgColor,
                    bubbleColor = resolvedBubbleColor,
                    sortOption = sortOption,
                    onSortOptionChange = {
                        sortOption = it
                        db.sortOptionKey = it.key
                        if (it.isStorageSort) {
                            ensureStorageComputed(false)
                        }
                    },
                    onAccountChanged = {
                        activeSession = null
                        refreshKey++
                        isLoaded = db.isLoaded
                        needsUnlock = db.needsUnlock
                        sessions = db.sessions
                    },
                    onBack = { showSettings = false }
                )
            }
            needsUnlock -> {
                LockScreen(
                    db = db,
                    onUnlocked = {
                        refreshKey++
                        isLoaded = db.isLoaded
                        needsUnlock = db.needsUnlock
                        sessions = db.sessions
                    },
                    onOpenSettings = { showSettings = true }
                )
            }
            selected != null -> {
                BackHandler { activeSession = null }
                ChatDetailScreen(
                    db = db,
                    session = selected,
                    fontScale = fontScale,
                    pageBgColor = resolvedBgColor,
                    bubbleColor = resolvedBubbleColor,
                    onBack = { activeSession = null },
                    onOpenSession = { activeSession = it }
                )
            }
            else -> {
                SessionHomeScreen(
                    db = db,
                    isLoaded = isLoaded,
                    activeAccountName = db.activeAccount.name,
                    statusMessage = db.statusMessage,
                    sessions = sessions,
                    showListPreview = showListPreview,
                    showListDividers = showListDividers,
                    uiTheme = uiTheme,
                    onUiThemeChange = {
                        uiTheme = it
                        db.uiTheme = it
                    },
                    sortOption = sortOption,
                    onSortOptionChange = {
                        sortOption = it
                        db.sortOptionKey = it.key
                        if (it.isStorageSort) {
                            ensureStorageComputed(false)
                        }
                    },
                    sessionStorageMap = sessionStorageMap,
                    isCalculatingStorage = isCalculatingStorage,
                    pageBgColor = resolvedBgColor,
                    isLightBg = isLightBg,
                    primaryTextColor = resolvedPrimaryText,
                    secondaryTextColor = resolvedSecondaryText,
                    onOpenSettings = { showSettings = true },
                    onRefresh = triggerReload,
                    onSelectSession = { activeSession = it }
                )
            }
        }
    }
    }
}

@Composable
private fun LockScreen(
    db: DatabaseManager,
    onUnlocked: () -> Unit,
    onOpenSettings: () -> Unit
) {
    var passcode by remember { mutableStateOf("") }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    val hasMeta = db.isVaultConfiguredForActive()

    Box(
        modifier = Modifier.fillMaxSize().padding(28.dp),
        contentAlignment = Alignment.Center
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Text("FoxMemory", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
            Text(
                if (hasMeta) "检测到 iOS FMX1 加密数据包（${db.activeAccount.name}）"
                else "检测到 .enc 加密数据库，但缺少 foxmemory_vault.json",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            if (hasMeta) {
                OutlinedTextField(
                    value = passcode,
                    onValueChange = { passcode = it; errorMsg = null },
                    label = { Text("输入 iOS 端加密口令") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                errorMsg?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
                Button(
                    onClick = {
                        if (db.unlockActiveVault(passcode)) {
                            onUnlocked()
                        } else {
                            errorMsg = "口令不正确或 foxmemory_vault.json 不匹配"
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("解锁并加载聊天记录")
                }
            }
            TextButton(onClick = onOpenSettings) {
                Text("进入设置（导入 foxmemory_vault.json 或切换账号）")
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsScreen(
    db: DatabaseManager,
    fontScale: Float,
    onFontScaleChange: (Float) -> Unit,
    showListPreview: Boolean,
    onShowListPreviewChange: (Boolean) -> Unit,
    showListDividers: Boolean,
    onShowListDividersChange: (Boolean) -> Unit,
    uiTheme: String,
    onUiThemeChange: (String) -> Unit,
    bgColorHex: String,
    onBgColorHexChange: (String) -> Unit,
    bubbleColorHex: String,
    onBubbleColorHexChange: (String) -> Unit,
    textColorHex: String,
    onTextColorHexChange: (String) -> Unit,
    themePresetId: String,
    onApplyPreset: (ThemePreset) -> Unit,
    pageBgColor: Color,
    bubbleColor: Color,
    sortOption: SessionSortOption,
    onSortOptionChange: (SessionSortOption) -> Unit,
    onAccountChanged: () -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lanSync = remember { LanSyncManager(context.applicationContext) }
    var accounts by remember { mutableStateOf(db.accounts) }
    var activeId by remember { mutableStateOf(db.activeAccountId) }
    var statusToast by remember { mutableStateOf<String?>(null) }
    var showAddDialog by remember { mutableStateOf(false) }
    var newAccountName by remember { mutableStateOf("") }
    var accountToDelete by remember { mutableStateOf<LocalAccount?>(null) }
    var isHosting by remember { mutableStateOf(false) }
    var hostPin by remember { mutableStateOf("") }
    var hostAddr by remember { mutableStateOf("") }
    var isBrowsing by remember { mutableStateOf(false) }
    var peers by remember { mutableStateOf<List<DiscoveredPeer>>(emptyList()) }
    var lanStatus by remember { mutableStateOf<String?>(null) }
    var selectedPeer by remember { mutableStateOf<DiscoveredPeer?>(null) }
    var peerPinInput by remember { mutableStateOf("") }
    var manualHost by remember { mutableStateOf("") }
    var manualPort by remember { mutableStateOf("") }
    var manualPin by remember { mutableStateOf("") }
    var manualTargetAccountId by remember { mutableStateOf("__new__") }
    var manualTargetName by remember { mutableStateOf("") }
    var peerTargetAccountId by remember { mutableStateOf("__new__") }
    var peerTargetName by remember { mutableStateOf("") }
    var isPulling by remember { mutableStateOf(false) }
    var shareOnlySelected by remember { mutableStateOf(false) }
    var selectedShareUsernames by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showSharePickerDialog by remember { mutableStateOf(false) }
    var sharePickerQuery by remember { mutableStateOf("") }
    var isPreparingShare by remember { mutableStateOf(false) }
    var shareErrorText by remember { mutableStateOf<String?>(null) }

    fun resolveTargetAccount(selectedId: String, customName: String, fallbackName: String): LocalAccount {
        if (selectedId != "__new__") {
            db.accounts.firstOrNull { it.id == selectedId }?.let { return it }
        }
        val trimmed = customName.trim().ifEmpty { fallbackName }
        return db.accounts.firstOrNull { it.name == trimmed } ?: db.createAccount(trimmed)
    }

    var pullProgress by remember { mutableStateOf(TransferProgress()) }
    var sentFiles by remember { mutableIntStateOf(0) }
    var sentBytes by remember { mutableLongStateOf(0L) }
    var lastSentFile by remember { mutableStateOf("") }

    val keepScreenOn = isHosting || pullProgress.isPulling
    DisposableEffect(keepScreenOn) {
        val window = (context as? Activity)?.window
        if (keepScreenOn) {
            window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            if (!isHosting && !pullProgress.isPulling) {
                window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    DisposableEffect(Unit) {
        lanSync.onPeersChanged = { peers = it }
        lanSync.onStatusChanged = { lanStatus = it }
        lanSync.onProgressChanged = { pullProgress = it }
        lanSync.onSendStatsChanged = { f, b, last ->
            sentFiles = f
            sentBytes = b
            lastSentFile = last
        }
        onDispose { if (!isHosting && !pullProgress.isPulling) lanSync.stopAll() }
    }

    Scaffold(
        containerColor = pageBgColor,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = pageBgColor),
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
                    }
                },
                title = { Text("设置") }
            )
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text(
                "账号与安全",
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp, top = 2.dp)
            )
            // Multi-account section
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("本地账号管理", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    Text("不同账号对应独立聊天记录包目录，切换互不干扰。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    accounts.forEach { acc ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .clickable {
                                    db.switchAccount(acc.id)
                                    activeId = db.activeAccountId
                                    onAccountChanged()
                                    statusToast = "已切换到「${acc.name}」"
                                }
                                .padding(vertical = 8.dp, horizontal = 8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    acc.name,
                                    fontWeight = if (acc.id == activeId) FontWeight.SemiBold else FontWeight.Normal
                                )
                                Text(
                                    if (acc.isDefault) "主目录 files/" else "accounts/${acc.id}/",
                                    fontSize = 11.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            if (acc.id == activeId) {
                                Icon(Icons.Filled.CheckCircle, contentDescription = "当前账号", tint = MaterialTheme.colorScheme.primary)
                            }
                            if (!acc.isDefault) {
                                IconButton(onClick = {
                                    accountToDelete = acc
                                }) {
                                    Icon(Icons.Filled.Delete, contentDescription = "删除账号", tint = MaterialTheme.colorScheme.error)
                                }
                            }
                        }
                    }
                    OutlinedButton(
                        onClick = {
                            newAccountName = ""
                            showAddDialog = true
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Icon(Icons.Filled.Add, contentDescription = null)
                        Spacer(Modifier.width(6.dp))
                        Text("新建本地账号")
                    }
                }
            }

            if (db.isVaultConfiguredForActive()) {
                ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("安全与加密", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        OutlinedButton(
                            onClick = {
                                db.lockVault()
                                onAccountChanged()
                                onBack()
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("立即锁定并清理临时解密缓存")
                        }
                    }
                }
            }

            Text(
                "AI 与时间旅行",
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp, top = 4.dp)
            )
            TimeTravelSettingsCard()
            Text(
                "数据与同步",
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.padding(start = 4.dp, top = 4.dp)
            )
            ArchiveIndexMergeCard(db = db, onAccountChanged = onAccountChanged)
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Wi-Fi 局域网握手互传（含全部媒体）", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    Text("支持 iOS ⇄ Android ⇄ 桌面版通过 _foxmemory._tcp 自动发现与 4 位 PIN 配对。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text("仅分享部分联系人", style = MaterialTheme.typography.bodyMedium)
                        Switch(
                            checked = shareOnlySelected,
                            enabled = !isHosting && !isPreparingShare,
                            onCheckedChange = {
                                shareOnlySelected = it
                                shareErrorText = null
                            }
                        )
                    }
                    if (shareOnlySelected) {
                        OutlinedButton(
                            onClick = {
                                sharePickerQuery = ""
                                showSharePickerDialog = true
                            },
                            enabled = !isHosting && !isPreparingShare,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("选择要共享的联系人（已选 ${selectedShareUsernames.size} 个）")
                        }
                    }
                    if (isPreparingShare) {
                        Text("正在生成筛选后的临时共享库…", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    shareErrorText?.let { err ->
                        Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                        Button(
                            onClick = {
                                shareErrorText = null
                                if (isHosting) {
                                    lanSync.stopHosting()
                                    isHosting = false
                                    hostPin = ""
                                    hostAddr = ""
                                    lanStatus = "已停止共享"
                                } else if (shareOnlySelected) {
                                    if (selectedShareUsernames.isEmpty()) {
                                        shareErrorText = "请先选择至少一个要共享的联系人"
                                    } else {
                                        isPreparingShare = true
                                        val picked = selectedShareUsernames.toSet()
                                        scope.launch(Dispatchers.IO) {
                                            val result = db.prepareFilteredSharePackage(picked)
                                            withContext(Dispatchers.Main) {
                                                isPreparingShare = false
                                                result.onSuccess { pkg ->
                                                    lanSync.startHosting(db.rootDir, db.activeAccount.name, pkg)
                                                    isHosting = lanSync.isHosting
                                                    hostPin = lanSync.pinCode
                                                    val ip = lanSync.localIpAddress() ?: "本机IP"
                                                    hostAddr = "$ip:${lanSync.hostingPort}"
                                                }.onFailure { e ->
                                                    shareErrorText = e.message ?: "生成筛选共享包失败"
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    lanSync.startHosting(db.rootDir, db.activeAccount.name)
                                    isHosting = lanSync.isHosting
                                    hostPin = lanSync.pinCode
                                    val ip = lanSync.localIpAddress() ?: "本机IP"
                                    hostAddr = "$ip:${lanSync.hostingPort}"
                                }
                            },
                            enabled = !isPreparingShare,
                            modifier = Modifier.weight(1f)
                        ) {
                            Text(if (isHosting) "停止共享" else "发送当前账号")
                        }
                        OutlinedButton(
                            onClick = {
                                if (isBrowsing) {
                                    lanSync.stopBrowsing()
                                    isBrowsing = false
                                } else {
                                    lanSync.startBrowsing()
                                    isBrowsing = true
                                }
                            },
                            modifier = Modifier.weight(1f)
                        ) {
                            Text(if (isBrowsing) "停止搜索" else "搜索附近设备")
                        }
                    }
                    if (isHosting) {
                        Text(
                            "共享地址：$hostAddr   配对 PIN：$hostPin",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.primary
                        )
                        if (sentFiles > 0) {
                            val sentMb = "%.1f".format(sentBytes / (1024.0 * 1024.0))
                            Text(
                                "已发送 $sentFiles 个文件（$sentMb MB） · $lastSentFile",
                                fontSize = 11.sp,
                                color = Color(0xFF248A3D),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                    if (pullProgress.isPulling || pullProgress.totalFiles > 0) {
                        val doneMb = "%.1f".format(pullProgress.doneBytes / (1024.0 * 1024.0))
                        val totalMb = "%.1f".format(pullProgress.totalBytes / (1024.0 * 1024.0))
                        val spdMb = "%.1f".format(pullProgress.speedBps / (1024.0 * 1024.0))
                        LinearProgressIndicator(
                            progress = { pullProgress.fraction },
                            modifier = Modifier.fillMaxWidth()
                        )
                        Text(
                            "${pullProgress.doneFiles}/${pullProgress.totalFiles} 个文件 · $doneMb/$totalMb MB · ${(pullProgress.fraction * 100).roundToInt()}% · $spdMb MB/s",
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.primary
                        )
                        if (pullProgress.currentFile.isNotBlank()) {
                            Text(
                                pullProgress.currentFile,
                                fontSize = 11.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (pullProgress.isPulling) {
                            TextButton(onClick = { lanSync.cancelPull() }) {
                                Text("取消接收", color = MaterialTheme.colorScheme.error)
                            }
                        }
                    }
                    if (peers.isNotEmpty()) {
                        Text("附近可接收设备（点击配对）：", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        peers.forEach { peer ->
                            OutlinedButton(
                                onClick = {
                                    peerPinInput = ""
                                    peerTargetAccountId = "__new__"
                                    peerTargetName = peer.name
                                    selectedPeer = peer
                                },
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Text("${peer.name} (${peer.host}:${peer.port})")
                            }
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp)
                    Text("手动输入地址接收（可选）", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = manualHost,
                            onValueChange = { manualHost = it },
                            placeholder = { Text("IP 地址") },
                            singleLine = true,
                            modifier = Modifier.weight(1.5f)
                        )
                        OutlinedTextField(
                            value = manualPort,
                            onValueChange = { manualPort = it },
                            placeholder = { Text("端口") },
                            singleLine = true,
                            modifier = Modifier.weight(0.9f)
                        )
                        OutlinedTextField(
                            value = manualPin,
                            onValueChange = { manualPin = it },
                            placeholder = { Text("PIN") },
                            singleLine = true,
                            modifier = Modifier.weight(0.8f)
                        )
                    }
                    TargetAccountPicker(
                        accounts = accounts,
                        selectedId = manualTargetAccountId,
                        customName = manualTargetName,
                        customPlaceholder = "新账号名称（如：小号 / 2026归档）",
                        onSelectId = { manualTargetAccountId = it },
                        onCustomNameChange = { manualTargetName = it }
                    )
                    OutlinedButton(
                        enabled = !isPulling && manualHost.isNotBlank() && manualPort.toIntOrNull() != null && manualPin.isNotBlank(),
                        onClick = {
                            val port = manualPort.toIntOrNull() ?: return@OutlinedButton
                            isPulling = true
                            lanStatus = "正在握手并拉取数据…"
                            scope.launch {
                                val targetAcc = resolveTargetAccount(manualTargetAccountId, manualTargetName, "Wi-Fi接收")
                                val targetDir = db.directoryFor(targetAcc.id)
                                val res = withContext(Dispatchers.IO) {
                                    lanSync.pullFromPeer(manualHost, port, manualPin, targetDir)
                                }
                                isPulling = false
                                res.fold(
                                    onSuccess = { (dev, count) ->
                                        db.switchAccount(targetAcc.id)
                                        accounts = db.accounts
                                        activeId = db.activeAccountId
                                        onAccountChanged()
                                        lanStatus = "已从「$dev」接收 $count 个文件（含媒体）并切换到「${targetAcc.name}」"
                                    },
                                    onFailure = {
                                        lanStatus = "已暂停并保留进度：${it.message}（再次选择「${targetAcc.name}」可断点续传）"
                                    }
                                )
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(if (isPulling) "正在传输…" else "按地址拉取到目标账号")
                    }
                    lanStatus?.let {
                        Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }

            // Chat list appearance options
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("外观与主题", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("列表显示最新一条消息内容", fontSize = 14.5.sp)
                            Text("关闭后对方昵称将垂直居中显示", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Switch(checked = showListPreview, onCheckedChange = onShowListPreviewChange)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text("显示列表条目分割线", fontSize = 14.5.sp)
                        Switch(checked = showListDividers, onCheckedChange = onShowListDividersChange)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    val assetPrefs = remember(context) {
                        context.getSharedPreferences("foxmemory_prefs", Context.MODE_PRIVATE)
                    }
                    val assetDoneKey = "assets_downloaded_${db.activeAccountId}"
                    val assetResultKey = "assets_result_${db.activeAccountId}"
                    var isAssetsDownloaded by remember(db.activeAccountId) {
                        mutableStateOf(assetPrefs.getBoolean(assetDoneKey, false))
                    }
                    var isDownloadingEmojis by remember { mutableStateOf(false) }
                    var emojiDownloadStatus by remember(db.activeAccountId) {
                        mutableStateOf(assetPrefs.getString(assetResultKey, null))
                    }
                    var emojiDownloadJob by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
                    Column(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text("缺失头像与表情包", fontSize = 14.5.sp)
                            if (isDownloadingEmojis) {
                                TextButton(onClick = {
                                    emojiDownloadJob?.cancel()
                                    emojiDownloadJob = null
                                    isDownloadingEmojis = false
                                    emojiDownloadStatus = "已取消下载"
                                }) {
                                    Text("取消", color = MaterialTheme.colorScheme.error)
                                }
                            } else if (isAssetsDownloaded) {
                                Text(
                                    "已执行下载",
                                    fontSize = 13.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            } else {
                                TextButton(onClick = {
                                    isDownloadingEmojis = true
                                    emojiDownloadStatus = "正在扫描缺失头像与表情包..."
                                    emojiDownloadJob = scope.launch {
                                        val avatarResult = withContext(Dispatchers.IO) {
                                            db.downloadMissingAvatars()
                                        }
                                        val xmls = withContext(Dispatchers.IO) {
                                            db.fetchEmojiMessageContents()
                                        }
                                        var emojiSummary = "未发现表情消息"
                                        if (xmls.isNotEmpty()) {
                                            val unique = linkedMapOf<String, RemoteEmojiFetcher.EmojiInfo>()
                                            for (xml in xmls) {
                                                val info = RemoteEmojiFetcher.parseInfo(xml) ?: continue
                                                if (!unique.containsKey(info.md5)) unique[info.md5] = info
                                            }
                                            val items = unique.values.toList()
                                            if (items.isEmpty()) {
                                                emojiSummary = "无可用表情链接"
                                            } else {
                                                var downloaded = 0
                                                var skipped = 0
                                                var failed = 0
                                                val total = items.size
                                                for ((idx, info) in items.withIndex()) {
                                                    val outcome = withContext(Dispatchers.IO) {
                                                        if (RemoteEmojiFetcher.getCachedFile(context, info.md5) != null) {
                                                            0
                                                        } else if (RemoteEmojiFetcher.fetchAndCache(context, info) != null) {
                                                            1
                                                        } else {
                                                            -1
                                                        }
                                                    }
                                                    when (outcome) {
                                                        0 -> skipped++
                                                        1 -> downloaded++
                                                        else -> failed++
                                                    }
                                                    if (idx == total - 1 || (idx + 1) % 5 == 0) {
                                                        emojiDownloadStatus = "表情包进度 ${idx + 1}/$total · 新增 $downloaded · 已存在 $skipped · 失败 $failed"
                                                    }
                                                }
                                                emojiSummary = "共 $total · 新增 $downloaded · 已存在 $skipped · 失败 $failed"
                                            }
                                        }
                                        val avatarSummary = when {
                                            avatarResult.missingCount == 0 -> "均已存在"
                                            avatarResult.totalWithUrl == 0 -> "缺失 ${avatarResult.missingCount}（归档无远程头像链接）"
                                            else -> "缺失 ${avatarResult.missingCount} · 新增 ${avatarResult.downloaded} · 已存在 ${avatarResult.skipped} · 失败 ${avatarResult.failed}"
                                        }
                                        val finalSummary = "已完成下载 — 头像：$avatarSummary；表情包：$emojiSummary"
                                        assetPrefs.edit()
                                            .putBoolean(assetDoneKey, true)
                                            .putString(assetResultKey, finalSummary)
                                            .apply()
                                        isAssetsDownloaded = true
                                        isDownloadingEmojis = false
                                        emojiDownloadJob = null
                                        emojiDownloadStatus = finalSummary
                                    }
                                }) {
                                    Text("下载缺失头像与表情包")
                                }
                            }
                        }
                        emojiDownloadStatus?.let { status ->
                            Text(
                                status,
                                fontSize = 11.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text("主界面布局", fontSize = 14.5.sp)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            FilterChip(
                                selected = uiTheme == "list",
                                onClick = { onUiThemeChange("list") },
                                label = { Text("列表视图") }
                            )
                            FilterChip(
                                selected = uiTheme == "capsule_grid",
                                onClick = { onUiThemeChange("capsule_grid") },
                                label = { Text("胶囊双列") }
                            )
                        }
                    }
                }
            }

            var expandColorSettings by remember { mutableStateOf(false) }
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { expandColorSettings = !expandColorSettings },
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column {
                            Text("主题与色彩自定义", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                            Text("内置配色、背景、文字与气泡颜色", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Text(
                            if (expandColorSettings) "收起" else "展开",
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                    androidx.compose.animation.AnimatedVisibility(visible = expandColorSettings) {
                        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("内置全局主题配色", style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
                            ThemePresetGridPicker(
                                presets = ThemePalette.presets,
                                selectedPresetId = themePresetId,
                                onSelect = onApplyPreset
                            )
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("全局背景颜色", style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
                            ColorGridPicker(
                                options = ThemePalette.backgrounds,
                                selectedHex = bgColorHex,
                                onSelect = onBgColorHexChange
                            )
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("全局文字颜色", style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
                            ColorGridPicker(
                                options = ThemePalette.texts,
                                selectedHex = textColorHex,
                                onSelect = onTextColorHexChange
                            )
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("对话气泡颜色（我方发送）", style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
                            ColorGridPicker(
                                options = ThemePalette.bubbles,
                                selectedHex = bubbleColorHex,
                                onSelect = onBubbleColorHexChange
                            )
                        }
                    }
                }
            }

            // Display & font scale section
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("聊天气泡字体大小", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        Text("${(fontScale * 100).roundToInt()}%", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Slider(
                        value = fontScale,
                        onValueChange = onFontScaleChange,
                        valueRange = 0.85f..1.40f
                    )
                    val previewIsLight = ThemePalette.isLightColor(bubbleColor)
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(16.dp))
                            .background(bubbleColor)
                            .then(
                                if (previewIsLight) Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(16.dp))
                                else Modifier
                            )
                            .padding(horizontal = 14.dp, vertical = 8.dp)
                    ) {
                        Text(
                            "你好，这是一条字体预览消息",
                            color = if (previewIsLight) Color(0xFF111111) else Color.White,
                            fontSize = (15.5f * fontScale).sp
                        )
                    }
                }
            }

            // About section
            var showOpenSourceLicenses by remember { mutableStateOf(false) }
            var showUsageGuide by remember { mutableStateOf(false) }
            var showSponsorDeveloper by remember { mutableStateOf(false) }
            var showFavoritesInSettings by remember { mutableStateOf(false) }
            var showSortMenuInSettings by remember { mutableStateOf(false) }
            var showDateChatsInSettings by remember { mutableStateOf(false) }
            var selectedDateKeyInSettings by remember { mutableStateOf("") }
            var dateSessionsInSettings by remember { mutableStateOf<List<DatabaseManager.DayChatSessionEntry>>(emptyList()) }
            var loadingDateSessionsInSettings by remember { mutableStateOf(false) }

            // List & Favorites section (moved from home top bar)
            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("列表与收藏", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showFavoritesInSettings = true }
                            .padding(vertical = 2.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("收藏夹", fontSize = 14.5.sp)
                        Text("查看", fontSize = 13.5.sp, color = MaterialTheme.colorScheme.primary)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                val cal = Calendar.getInstance()
                                DatePickerDialog(
                                    context,
                                    { _, year, month, dayOfMonth ->
                                        val key = String.format(java.util.Locale.US, "%04d-%02d-%02d", year, month + 1, dayOfMonth)
                                        selectedDateKeyInSettings = key
                                        showDateChatsInSettings = true
                                        loadingDateSessionsInSettings = true
                                        scope.launch {
                                            dateSessionsInSettings = withContext(Dispatchers.IO) {
                                                db.fetchSessionsOnDate(key)
                                            }
                                            loadingDateSessionsInSettings = false
                                        }
                                    },
                                    cal.get(Calendar.YEAR),
                                    cal.get(Calendar.MONTH),
                                    cal.get(Calendar.DAY_OF_MONTH)
                                ).show()
                            }
                            .padding(vertical = 2.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("按日期选择聊天", fontSize = 14.5.sp)
                        Text("选择日期", fontSize = 13.5.sp, color = MaterialTheme.colorScheme.primary)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Box(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { showSortMenuInSettings = true }
                                .padding(vertical = 2.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("聊天记录排序方式", fontSize = 14.5.sp)
                            Text(sortOption.label, fontSize = 13.5.sp, color = MaterialTheme.colorScheme.primary)
                        }
                        DropdownMenu(
                            expanded = showSortMenuInSettings,
                            onDismissRequest = { showSortMenuInSettings = false }
                        ) {
                            SessionSortOption.values().forEach { opt ->
                                DropdownMenuItem(
                                    text = { Text(opt.label) },
                                    trailingIcon = if (sortOption == opt) {
                                        { Icon(Icons.Filled.Check, contentDescription = null, modifier = Modifier.size(18.dp)) }
                                    } else null,
                                    onClick = {
                                        showSortMenuInSettings = false
                                        onSortOptionChange(opt)
                                    }
                                )
                            }
                        }
                    }
                }
            }
            if (showFavoritesInSettings) {
                FavoritesDialog(db = db, onDismiss = { showFavoritesInSettings = false })
            }
            if (showDateChatsInSettings) {
                AlertDialog(
                    onDismissRequest = { showDateChatsInSettings = false },
                    title = { Text("$selectedDateKeyInSettings 聊天列表") },
                    text = {
                        if (loadingDateSessionsInSettings) {
                            Text("正在加载当日会话列表…")
                        } else if (dateSessionsInSettings.isEmpty()) {
                            Text("当天未找到聊天记录。")
                        } else {
                            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                items(dateSessionsInSettings.size) { i ->
                                    val entry = dateSessionsInSettings[i]
                                    Row(modifier = Modifier.fillMaxWidth()) {
                                        Text(entry.session.title, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        Text("${entry.messageCount} 条", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    },
                    confirmButton = {
                        TextButton(onClick = { showDateChatsInSettings = false }) { Text("关闭") }
                    }
                )
            }

            Surface(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showSponsorDeveloper = true },
                shape = RoundedCornerShape(16.dp),
                color = Color(0xFF146B40),
                tonalElevation = 2.dp
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Filled.Favorite,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(20.dp)
                        )
                        Text(
                            "赞助开发者",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White
                        )
                    }
                    Text(
                        "请喝杯咖啡",
                        fontSize = 13.sp,
                        color = Color.White.copy(alpha = 0.9f)
                    )
                }
            }

            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("关于", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("开发者", fontSize = 14.5.sp)
                        Text("小宗Makvo", fontSize = 14.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("版本", fontSize = 14.5.sp)
                        Text("FoxMemory Android v1.3.5 (59)", fontSize = 14.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showUsageGuide = true }
                            .padding(vertical = 2.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("使用引导", fontSize = 14.5.sp)
                        Text("查看", fontSize = 13.5.sp, color = MaterialTheme.colorScheme.primary)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showOpenSourceLicenses = true }
                            .padding(vertical = 2.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("开源许可与版权声明", fontSize = 14.5.sp)
                        Text("查看", fontSize = 13.5.sp, color = MaterialTheme.colorScheme.primary)
                    }
                }
            }
            if (showUsageGuide) {
                UsageGuideDialog(onDismiss = { showUsageGuide = false })
            }
            if (showOpenSourceLicenses) {
                OpenSourceLicensesDialog(onDismiss = { showOpenSourceLicenses = false })
            }
            if (showSponsorDeveloper) {
                SponsorDeveloperDialog(onDismiss = { showSponsorDeveloper = false })
            }

            statusToast?.let { msg ->
                Text(msg, fontSize = 13.sp, color = MaterialTheme.colorScheme.primary)
            }
        }
    }

    selectedPeer?.let { peer ->
        AlertDialog(
            onDismissRequest = { selectedPeer = null },
            title = { Text("配对接收：${peer.name}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("${peer.host}:${peer.port}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    OutlinedTextField(
                        value = peerPinInput,
                        onValueChange = { peerPinInput = it },
                        placeholder = { Text("输入对方显示的 4 位 PIN") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    TargetAccountPicker(
                        accounts = accounts,
                        selectedId = peerTargetAccountId,
                        customName = peerTargetName,
                        customPlaceholder = "新账号名称（留空则用设备名）",
                        onSelectId = { peerTargetAccountId = it },
                        onCustomNameChange = { peerTargetName = it }
                    )
                    Text(
                        "导入第二个账号时，请填写新名称避免覆盖已有目录。",
                        fontSize = 11.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !isPulling && peerPinInput.isNotBlank(),
                    onClick = {
                        val pin = peerPinInput.trim()
                        val targetAcc = resolveTargetAccount(peerTargetAccountId, peerTargetName, peer.name)
                        selectedPeer = null
                        isPulling = true
                        lanStatus = "正在从「${peer.name}」接收数据到「${targetAcc.name}」…"
                        scope.launch {
                            val targetDir = db.directoryFor(targetAcc.id)
                            val res = withContext(Dispatchers.IO) {
                                lanSync.pullFromPeer(peer.host, peer.port, pin, targetDir)
                            }
                            isPulling = false
                            res.fold(
                                onSuccess = { (dev, count) ->
                                    db.switchAccount(targetAcc.id)
                                    accounts = db.accounts
                                    activeId = db.activeAccountId
                                    onAccountChanged()
                                    lanStatus = "已从「$dev」接收 $count 个文件（含媒体）并切换到「${targetAcc.name}」"
                                },
                                onFailure = {
                                    lanStatus = "已暂停并保留进度：${it.message}（再次选择「${targetAcc.name}」可断点续传）"
                                }
                            )
                        }
                    }
                ) { Text("配对并接收") }
            },
            dismissButton = {
                TextButton(onClick = { selectedPeer = null }) { Text("取消") }
            }
        )
    }

    accountToDelete?.let { target ->
        AlertDialog(
            onDismissRequest = { accountToDelete = null },
            title = { Text("删除账号") },
            text = { Text("确认删除账号「${target.name}」吗？此操作将移除该账号的本地目录及已导入的数据。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        db.deleteAccount(target.id)
                        accounts = db.accounts
                        activeId = db.activeAccountId
                        accountToDelete = null
                        onAccountChanged()
                        statusToast = "已删除账号「${target.name}」"
                    }
                ) {
                    Text("删除", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { accountToDelete = null }) { Text("取消") }
            }
        )
    }

    if (showSharePickerDialog) {
        val terms = sharePickerQuery.trim().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val filteredSessions = db.sessions.filter {
            terms.isEmpty() || matchesContactQuery(it, terms)
        }
        AlertDialog(
            onDismissRequest = { showSharePickerDialog = false },
            title = { Text("选择共享联系人（${selectedShareUsernames.size}）") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = sharePickerQuery,
                        onValueChange = { sharePickerQuery = it },
                        placeholder = { Text("搜索联系人 / 群聊") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        TextButton(onClick = {
                            selectedShareUsernames = selectedShareUsernames + filteredSessions.map { it.username }
                        }) { Text("全选") }
                        TextButton(onClick = {
                            selectedShareUsernames = selectedShareUsernames - filteredSessions.map { it.username }.toSet()
                        }) { Text("清空") }
                    }
                    LazyColumn(modifier = Modifier.heightIn(max = 300.dp)) {
                        items(filteredSessions, key = { it.username }) { session ->
                            val checked = session.username in selectedShareUsernames
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        selectedShareUsernames = if (checked) {
                                            selectedShareUsernames - session.username
                                        } else {
                                            selectedShareUsernames + session.username
                                        }
                                    }
                                    .padding(vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Checkbox(
                                    checked = checked,
                                    onCheckedChange = { isChecked ->
                                        selectedShareUsernames = if (isChecked) {
                                            selectedShareUsernames + session.username
                                        } else {
                                            selectedShareUsernames - session.username
                                        }
                                    }
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        session.title,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        style = MaterialTheme.typography.bodyMedium
                                    )
                                    if (session.messageCount > 0) {
                                        Text(
                                            "${session.messageCount} 条消息",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showSharePickerDialog = false }) { Text("完成") }
            }
        )
    }

    if (showAddDialog) {
        AlertDialog(
            onDismissRequest = { showAddDialog = false },
            title = { Text("新建本地账号") },
            text = {
                OutlinedTextField(
                    value = newAccountName,
                    onValueChange = { newAccountName = it },
                    placeholder = { Text("例如：备用号 / 2024归档") },
                    singleLine = true
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val acc = db.createAccount(newAccountName)
                    db.switchAccount(acc.id)
                    accounts = db.accounts
                    activeId = db.activeAccountId
                    showAddDialog = false
                    onAccountChanged()
                    statusToast = "已创建并切换到「${acc.name}」"
                }) { Text("创建并切换") }
            },
            dismissButton = {
                TextButton(onClick = { showAddDialog = false }) { Text("取消") }
            }
        )
    }
}

@Composable
private fun TargetAccountPicker(
    accounts: List<LocalAccount>,
    selectedId: String,
    customName: String,
    customPlaceholder: String,
    onSelectId: (String) -> Unit,
    onCustomNameChange: (String) -> Unit
) {
    var expanded by remember { mutableStateOf(false) }
    val label = if (selectedId == "__new__") {
        "新建 / 按名称独立目录"
    } else {
        val acc = accounts.firstOrNull { it.id == selectedId }
        if (acc != null) "已有：${acc.name}" else "新建 / 按名称独立目录"
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
        Box(modifier = Modifier.fillMaxWidth()) {
            OutlinedButton(
                onClick = { expanded = true },
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("目标账号：$label", maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                DropdownMenuItem(
                    text = { Text("新建 / 按名称独立目录") },
                    onClick = {
                        onSelectId("__new__")
                        expanded = false
                    }
                )
                accounts.forEach { acc ->
                    DropdownMenuItem(
                        text = { Text("已有：${acc.name}") },
                        onClick = {
                            onSelectId(acc.id)
                            expanded = false
                        }
                    )
                }
            }
        }
        if (selectedId == "__new__") {
            OutlinedTextField(
                value = customName,
                onValueChange = onCustomNameChange,
                placeholder = { Text(customPlaceholder) },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
        }
    }
}

@Composable
private fun ThemePresetGridPicker(
    presets: List<ThemePreset>,
    selectedPresetId: String,
    onSelect: (ThemePreset) -> Unit
) {
    val rows = presets.chunked(2)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
        rows.forEach { rowItems ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                rowItems.forEach { preset ->
                    val isSelected = selectedPresetId == preset.id
                    val previewBg = if (preset.bgHex == "default") Color(0xFFF2F2F7) else (parseHexColor(preset.bgHex) ?: Color(0xFFF2F2F7))
                    val previewBubble = parseHexColor(preset.bubbleHex) ?: Color(0xFF007AFF)
                    val previewAccent = parseHexColor(preset.accentHex) ?: Color(0xFF007AFF)
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        tonalElevation = 1.dp,
                        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f),
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(12.dp))
                            .border(
                                width = if (isSelected) 1.8.dp else 0.7.dp,
                                color = if (isSelected) previewAccent else Color.Gray.copy(alpha = 0.28f),
                                shape = RoundedCornerShape(12.dp)
                            )
                            .clickable { onSelect(preset) }
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(9.dp)
                        ) {
                            Box(modifier = Modifier.size(30.dp)) {
                                Box(
                                    modifier = Modifier
                                        .size(28.dp)
                                        .clip(CircleShape)
                                        .background(previewBg)
                                        .border(0.8.dp, Color.Gray.copy(alpha = 0.35f), CircleShape)
                                )
                                Box(
                                    modifier = Modifier
                                        .size(13.dp)
                                        .align(Alignment.BottomEnd)
                                        .clip(CircleShape)
                                        .background(previewBubble)
                                )
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    preset.name,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    preset.subtitle,
                                    fontSize = 10.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            if (isSelected) {
                                Icon(
                                    Icons.Filled.CheckCircle,
                                    contentDescription = "已选中",
                                    tint = previewAccent,
                                    modifier = Modifier.size(16.dp)
                                )
                            }
                        }
                    }
                }
                if (rowItems.size < 2) {
                    Spacer(modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun ColorGridPicker(
    options: List<ThemeSwatch>,
    selectedHex: String,
    onSelect: (String) -> Unit
) {
    val rows = options.chunked(5)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
        rows.forEach { rowItems ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                rowItems.forEach { swatch ->
                    val isSelected = selectedHex.equals(swatch.hex, ignoreCase = true)
                    val checkTint = if (swatch.previewColor.luminance() > 0.6f) Color.Black else Color.White
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier
                            .weight(1f)
                            .clickable { onSelect(swatch.hex) }
                    ) {
                        Box(
                            modifier = Modifier
                                .size(38.dp)
                                .clip(CircleShape)
                                .background(swatch.previewColor)
                                .border(
                                    width = if (isSelected) 2.5.dp else 1.dp,
                                    color = if (isSelected) MaterialTheme.colorScheme.primary else Color.Gray.copy(alpha = 0.35f),
                                    shape = CircleShape
                                ),
                            contentAlignment = Alignment.Center
                        ) {
                            if (isSelected) {
                                Icon(
                                    Icons.Filled.Check,
                                    contentDescription = "已选中",
                                    tint = checkTint,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        Spacer(Modifier.height(4.dp))
                        Text(
                            swatch.label,
                            fontSize = 10.sp,
                            color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SessionHomeScreen(
    db: DatabaseManager,
    isLoaded: Boolean,
    activeAccountName: String,
    statusMessage: String,
    sessions: List<ChatSession>,
    showListPreview: Boolean,
    showListDividers: Boolean,
    uiTheme: String,
    onUiThemeChange: (String) -> Unit,
    sortOption: SessionSortOption,
    onSortOptionChange: (SessionSortOption) -> Unit,
    sessionStorageMap: Map<String, Long>,
    isCalculatingStorage: Boolean,
    pageBgColor: Color,
    isLightBg: Boolean,
    primaryTextColor: Color,
    secondaryTextColor: Color,
    onOpenSettings: () -> Unit,
    onRefresh: () -> Unit,
    onSelectSession: (ChatSession) -> Unit
) {
    val context = LocalContext.current
    LaunchedEffect(Unit) { PinnedSessionsStore.ensureLoaded(context) }
    val pinnedUsernames = PinnedSessionsStore.pinnedState.value
    var query by remember { mutableStateOf("") }
    var showSortMenu by remember { mutableStateOf(false) }
    var showTimeTravel by remember { mutableStateOf(false) }
    var showFavorites by remember { mutableStateOf(false) }

    val sortedSessions = remember(sessions, sortOption, sessionStorageMap, pinnedUsernames) {
        val base = when (sortOption) {
            SessionSortOption.TIME_DESC -> sessions.sortedByDescending { it.lastTimestamp }
            SessionSortOption.TIME_ASC -> sessions.sortedBy { it.lastTimestamp }
            SessionSortOption.COUNT_DESC -> sessions.sortedByDescending { it.messageCount }
            SessionSortOption.COUNT_ASC -> sessions.sortedBy { it.messageCount }
            SessionSortOption.SIZE_DESC -> sessions.sortedByDescending { sessionStorageMap[it.username] ?: it.storageBytes }
            SessionSortOption.SIZE_ASC -> sessions.sortedBy { sessionStorageMap[it.username] ?: it.storageBytes }
        }
        val (pinned, others) = base.partition { it.username in pinnedUsernames }
        pinned + others
    }

    val filtered = remember(sortedSessions, query) {
        val terms = query.trim().lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (terms.isEmpty()) {
            sortedSessions
        } else {
            val contactMatches = sortedSessions.filter { matchesContactQuery(it, terms) }
            val contactIds = contactMatches.map { it.username }.toHashSet()
            val previewMatches = sortedSessions.filter { s ->
                s.username !in contactIds && terms.all { s.lastPreview.lowercase().contains(it) }
            }
            contactMatches + previewMatches
        }
    }

    val resolvedPrimary = if (primaryTextColor == Color.Unspecified) MaterialTheme.colorScheme.onSurface else primaryTextColor
    val resolvedSecondary = if (secondaryTextColor == Color.Unspecified) MaterialTheme.colorScheme.onSurfaceVariant else secondaryTextColor

    Scaffold(
        containerColor = pageBgColor,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = pageBgColor),
                navigationIcon = {
                    val hasModelUpdate = TimeTravelModels.updatedModelIdsState.value.isNotEmpty()
                    IconButton(onClick = onOpenSettings) {
                        Box {
                            Icon(imageVector = Icons.Filled.Settings, contentDescription = "设置与账号")
                            if (hasModelUpdate) {
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .align(Alignment.TopEnd)
                                        .background(Color(0xFFFF9500), CircleShape)
                                )
                            }
                        }
                    }
                },
                title = {},
                actions = {
                    TimeTravelOrbButton(onClick = { showTimeTravel = true })
                }
            )
        }
    ) { padding ->
        Box(modifier = Modifier.fillMaxSize().padding(padding)) {
            Column(modifier = Modifier.fillMaxSize()) {
                if (!isLoaded || sessions.isEmpty()) {
                    var showEmptyGuide by remember { mutableStateOf(false) }
                    Box(modifier = Modifier.fillMaxSize().padding(20.dp), contentAlignment = Alignment.Center) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Text("尚未导入聊天记录", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            Text(
                                "首次使用或当前账号暂无数据时，请先在电脑端使用 FoxMemory Studio 导出聊天记录包，再导入到手机。",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                                Column(
                                    modifier = Modifier.padding(14.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp)
                                ) {
                                    Text("快速开始：", fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp)
                                    Text("1. 前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 下载电脑端 FoxMemory Studio（macOS / Windows）", fontSize = 12.5.sp)
                                    Text("2. 在 Studio 中选择「电脑端直连导出」或「iOS 未加密备份直读」，导出聊天记录包", fontSize = 12.5.sp)
                                    Text("3. 在「设置 → 聊天记录管理」通过 Wi-Fi 无线互传导入，或放入本 App 数据目录", fontSize = 12.5.sp)
                                }
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                OutlinedButton(onClick = { showEmptyGuide = true }) { Text("查看详细引导") }
                                Button(onClick = onOpenSettings) { Text("去导入 / 切换账号") }
                            }
                            TextButton(onClick = onRefresh) { Text("重新扫描") }
                        }
                    }
                    if (showEmptyGuide) {
                        UsageGuideDialog(onDismiss = { showEmptyGuide = false })
                    }
                    return@Column
                }

                val glassFill = if (isLightBg) Color.White.copy(alpha = 0.62f) else Color.White.copy(alpha = 0.14f)
                val glassBorder = if (isLightBg) Color.White.copy(alpha = 0.85f) else Color.White.copy(alpha = 0.28f)
                val glassFg = if (isLightBg) Color(0xFF1C1C1E) else Color(0xFFF5F5F7)
                val glassHint = if (isLightBg) Color(0xFF6E6E73) else Color(0xFFA1A1A6)

                TextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("搜索联系人或会话", color = glassHint, fontSize = 15.sp) },
                    leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null, tint = glassHint) },
                    singleLine = true,
                    colors = TextFieldDefaults.colors(
                        focusedContainerColor = glassFill,
                        unfocusedContainerColor = glassFill,
                        focusedIndicatorColor = Color.Transparent,
                        unfocusedIndicatorColor = Color.Transparent,
                        focusedTextColor = glassFg,
                        unfocusedTextColor = glassFg
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 8.dp)
                        .clip(CircleShape)
                        .border(1.dp, glassBorder, CircleShape),
                    shape = CircleShape
                )

                if (uiTheme == "capsule_grid") {
                    CapsuleTwoColumnGrid(
                        db = db,
                        sessions = filtered,
                        showStorageSize = sortOption.isStorageSort,
                        sessionStorageMap = sessionStorageMap,
                        isLightBg = isLightBg,
                        pinnedUsernames = pinnedUsernames,
                        onTogglePin = { PinnedSessionsStore.togglePin(context, it.username) },
                        onSelect = onSelectSession
                    )
                } else {
                    LazyColumn(modifier = Modifier.fillMaxSize()) {
                        items(filtered, key = { it.username }) { s ->
                            val storageBytes = if (sortOption.isStorageSort) (sessionStorageMap[s.username] ?: s.storageBytes) else null
                            SessionListRow(
                                db = db,
                                session = s,
                                showPreview = showListPreview,
                                primaryTextColor = resolvedPrimary,
                                secondaryTextColor = resolvedSecondary,
                                storageBytes = storageBytes,
                                isPinned = s.username in pinnedUsernames,
                                onTogglePin = { PinnedSessionsStore.togglePin(context, s.username) }
                            ) { onSelectSession(s) }
                            if (showListDividers) {
                                HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            }
                        }
                    }
                }
            }

            if (isCalculatingStorage && sortOption.isStorageSort) {
                Surface(
                    shape = CircleShape,
                    tonalElevation = 4.dp,
                    shadowElevation = 4.dp,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 18.dp)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                        Text("正在计算各会话存储占用...", fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
        }
    }
    if (showTimeTravel) {
        TimeTravelDialog(db = db, onDismiss = { showTimeTravel = false })
    }
    if (showFavorites) {
        FavoritesDialog(db = db, onDismiss = { showFavorites = false })
    }
}

private val capsuleAccentPalette = listOf(
    Color(red = 0.16f, green = 0.49f, blue = 0.98f),
    Color(red = 0.20f, green = 0.68f, blue = 0.44f),
    Color(red = 0.95f, green = 0.48f, blue = 0.24f),
    Color(red = 0.56f, green = 0.36f, blue = 0.94f),
    Color(red = 0.36f, green = 0.45f, blue = 0.56f)
)

private fun capsuleAccentColor(username: String): Color {
    var h = 5381UL
    for (b in username.toByteArray(Charsets.UTF_8)) {
        h = ((h shl 5) + h) + (b.toUByte().toULong())
    }
    val idx = (h % capsuleAccentPalette.size.toULong()).toInt()
    return capsuleAccentPalette[idx]
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CapsuleTwoColumnGrid(
    db: DatabaseManager,
    sessions: List<ChatSession>,
    showStorageSize: Boolean,
    sessionStorageMap: Map<String, Long>,
    isLightBg: Boolean,
    pinnedUsernames: Set<String> = emptySet(),
    onTogglePin: (ChatSession) -> Unit = {},
    onSelect: (ChatSession) -> Unit
) {
    val pillBaseBg = if (isLightBg) Color.White.copy(alpha = 0.95f) else Color(0xFF2C2C2E).copy(alpha = 0.95f)
    val pillTitleColor = if (isLightBg) Color(0xFF111111) else Color(0xFFF5F5F7)
    val pillSubtitleColor = if (isLightBg) Color(0xFF6E6E73) else Color(0xFFA1A1A6)

    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        gridItems(sessions, key = { it.username }) { session ->
            val accent = remember(session.username) { capsuleAccentColor(session.username) }
            val bytes = sessionStorageMap[session.username] ?: session.storageBytes
            val isPinned = session.username in pinnedUsernames
            var showPinMenu by remember { mutableStateOf(false) }
            val subtitle = if (showStorageSize && bytes > 0L) {
                SessionSortOption.formatBytes(bytes)
            } else if (session.messageCount > 0) {
                "${session.messageCount} 条"
            } else {
                null
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .clip(CircleShape)
                    .background(pillBaseBg)
                    .background(accent.copy(alpha = 0.08f))
                    .border(0.9.dp, accent.copy(alpha = 0.28f), CircleShape)
                    .combinedClickable(
                        onClick = { onSelect(session) },
                        onLongClick = { showPinMenu = true }
                    )
                    .padding(start = 9.dp, end = 12.dp),
                contentAlignment = Alignment.CenterStart
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    ContactAvatarCircle(
                        db = db,
                        avatarPath = session.avatarPath,
                        fallbackText = session.avatarText,
                        contentDescription = session.title,
                        backgroundColor = accent,
                        size = 34.dp,
                        fontSize = 14.sp
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (isPinned) {
                                Icon(
                                    imageVector = Icons.Filled.Star,
                                    contentDescription = "已置顶",
                                    tint = Color(0xFFF59E0B),
                                    modifier = Modifier.size(12.dp).padding(end = 2.dp)
                                )
                            }
                            Text(
                                session.title,
                                color = pillTitleColor,
                                fontSize = 13.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (subtitle != null) {
                            Text(
                                subtitle,
                                color = pillSubtitleColor,
                                fontSize = 10.sp,
                                fontWeight = FontWeight.Medium,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                }
                DropdownMenu(
                    expanded = showPinMenu,
                    onDismissRequest = { showPinMenu = false }
                ) {
                    DropdownMenuItem(
                        text = { Text(if (isPinned) "取消置顶" else "置顶对话") },
                        onClick = {
                            showPinMenu = false
                            onTogglePin(session)
                        }
                    )
                }
            }
        }
    }
}

@Composable
private fun avatarColor(seed: String): Color {
    val palette = listOf(
        Color(0xFF2979FF),
        Color(0xFF33AD70),
        Color(0xFFF27A3D),
        Color(0xFF8F5CF0),
        Color(0xFF5C738F)
    )
    return palette[abs(seed.hashCode()) % palette.size]
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SessionListRow(
    db: DatabaseManager,
    session: ChatSession,
    showPreview: Boolean,
    primaryTextColor: Color,
    secondaryTextColor: Color,
    storageBytes: Long? = null,
    isPinned: Boolean = false,
    onTogglePin: () -> Unit = {},
    onClick: () -> Unit
) {
    val trailingBadge = remember(storageBytes, session.messageCount) {
        if (storageBytes != null && storageBytes > 0L) SessionSortOption.formatBytes(storageBytes)
        else if (session.messageCount > 0) "${session.messageCount}"
        else null
    }
    var showPinMenu by remember { mutableStateOf(false) }
    Box(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = { showPinMenu = true }
                )
                .padding(horizontal = 16.dp, vertical = if (showPreview) 12.dp else 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            ContactAvatarCircle(
                db = db,
                avatarPath = session.avatarPath,
                fallbackText = session.avatarText,
                contentDescription = session.title,
                backgroundColor = avatarColor(session.username),
                size = 46.dp,
                fontSize = 18.sp
            )
            Spacer(modifier = Modifier.width(12.dp))
            if (showPreview) {
                Column(modifier = Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (isPinned) {
                            Icon(
                                imageVector = Icons.Filled.Star,
                                contentDescription = "已置顶",
                                tint = Color(0xFFF59E0B),
                                modifier = Modifier.size(14.dp).padding(end = 3.dp)
                            )
                        }
                        Text(
                            session.title,
                            color = primaryTextColor,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 16.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f)
                        )
                        if (trailingBadge != null) {
                            Text(trailingBadge, fontSize = 11.sp, color = secondaryTextColor)
                        }
                    }
                    if (session.lastPreview.isNotBlank()) {
                        Spacer(modifier = Modifier.height(2.dp))
                        Text(
                            session.lastPreview,
                            fontSize = 13.5.sp,
                            color = secondaryTextColor,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier.weight(1f),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (isPinned) {
                        Icon(
                            imageVector = Icons.Filled.Star,
                            contentDescription = "已置顶",
                            tint = Color(0xFFF59E0B),
                            modifier = Modifier.size(14.dp).padding(end = 3.dp)
                        )
                    }
                    Text(
                        session.title,
                        color = primaryTextColor,
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 16.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    if (trailingBadge != null) {
                        Spacer(modifier = Modifier.width(8.dp))
                        Text(trailingBadge, fontSize = 11.sp, color = secondaryTextColor)
                    }
                }
            }
        }
        DropdownMenu(
            expanded = showPinMenu,
            onDismissRequest = { showPinMenu = false }
        ) {
            DropdownMenuItem(
                text = { Text(if (isPinned) "取消置顶" else "置顶对话") },
                onClick = {
                    showPinMenu = false
                    onTogglePin()
                }
            )
        }
    }
}

@Composable
private fun ContactAvatarCircle(
    db: DatabaseManager,
    avatarPath: String?,
    fallbackText: String,
    contentDescription: String,
    backgroundColor: Color,
    size: androidx.compose.ui.unit.Dp,
    fontSize: androidx.compose.ui.unit.TextUnit
) {
    val avatarFile = remember(avatarPath) { db.resolveMediaFile(avatarPath) }
    val cacheKey = avatarFile?.absolutePath?.let { "$it|avatar160" }
    var bmp by remember(cacheKey) {
        mutableStateOf(cacheKey?.let { ChatBitmapCache.get(it) })
    }
    LaunchedEffect(cacheKey) {
        if (bmp == null && avatarFile != null && cacheKey != null) {
            bmp = withContext(Dispatchers.IO) {
                val bytes = db.loadDecryptedBytes(avatarFile) ?: return@withContext null
                decodeThumbnailBitmap(bytes, maxPixelSize = 160)?.also {
                    ChatBitmapCache.put(cacheKey, it)
                }
            }
        }
    }
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(backgroundColor),
        contentAlignment = Alignment.Center
    ) {
        val loaded = bmp
        if (loaded != null) {
            Image(
                bitmap = loaded.asImageBitmap(),
                contentDescription = contentDescription,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Crop
            )
        } else {
            Text(
                fallbackText,
                color = Color.White,
                fontWeight = FontWeight.SemiBold,
                fontSize = fontSize
            )
        }
    }
}

@Composable
private fun MemberAvatarCircle(
    db: DatabaseManager,
    member: GroupMember,
    size: androidx.compose.ui.unit.Dp,
    fontSize: androidx.compose.ui.unit.TextUnit
) {
    ContactAvatarCircle(
        db = db,
        avatarPath = member.avatarPath,
        fallbackText = member.avatarText,
        contentDescription = member.displayName,
        backgroundColor = avatarColor(member.username),
        size = size,
        fontSize = fontSize
    )
}

@Composable
private fun GroupMemberAvatarItem(
    db: DatabaseManager,
    member: GroupMember,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 2.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        MemberAvatarCircle(
            db = db,
            member = member,
            size = 44.dp,
            fontSize = 16.sp
        )
        Text(
            member.displayName,
            fontSize = 10.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            color = MaterialTheme.colorScheme.onSurface
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ChatDetailScreen(
    db: DatabaseManager,
    session: ChatSession,
    fontScale: Float,
    pageBgColor: Color,
    bubbleColor: Color,
    onBack: () -> Unit,
    onOpenSession: (ChatSession) -> Unit = {}
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // Stored newest-first (index 0 = latest) for LazyColumn(reverseLayout = true): zero-jump upward history paging.
    var messages by remember(session.username) { mutableStateOf<List<ChatMessage>>(emptyList()) }
    var isLoading by remember(session.username) { mutableStateOf(true) }
    var hasMoreOlder by remember(session.username) { mutableStateOf(true) }
    var isLoadingOlder by remember(session.username) { mutableStateOf(false) }
    var isMultiSelecting by remember(session.username) { mutableStateOf(false) }
    var selectedMessageIds by remember(session.username) { mutableStateOf<Set<String>>(emptySet()) }
    var favoriteToast by remember(session.username) { mutableStateOf<String?>(null) }
    LaunchedEffect(favoriteToast) {
        if (favoriteToast != null) {
            android.widget.Toast.makeText(context, favoriteToast, android.widget.Toast.LENGTH_SHORT).show()
            favoriteToast = null
        }
    }
    var hasInitialSettled by remember(session.username) { mutableStateOf(false) }
    var showProfile by remember { mutableStateOf(false) }
    var selectedNonContactMember by remember { mutableStateOf<GroupMember?>(null) }
    var showSearchDialog by remember { mutableStateOf(false) }
    var searchKeyword by remember { mutableStateOf("") }
    var searchResults by remember { mutableStateOf<List<ChatMessage>>(emptyList()) }
    var searchNotice by remember { mutableStateOf<String?>(null) }
    var showMediaOverview by remember { mutableStateOf(false) }
    var previewImage by remember { mutableStateOf<File?>(null) }
    var previewVideo by remember { mutableStateOf<File?>(null) }
    var highlightedMessageId by remember { mutableStateOf<String?>(null) }
    val listState = rememberLazyListState()
    val dateFmt = remember { SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault()) }

    val jumpToMessage: (ChatMessage) -> Unit = { target ->
        showSearchDialog = false
        scope.launch {
            val around = withContext(Dispatchers.IO) {
                db.fetchMessagesAround(session, target, radius = 40)
            }
            if (around.isNotEmpty()) {
                val reversedAround = around.asReversed()
                messages = reversedAround
                val idx = reversedAround.indexOfFirst { it.id == target.id }
                    .takeIf { it >= 0 }
                    ?: reversedAround.indexOfFirst { it.localId == target.localId && it.createTime == target.createTime }
                        .coerceAtLeast(0)
                val resolvedId = reversedAround[idx].id
                highlightedMessageId = resolvedId
                kotlinx.coroutines.delay(50)
                val vpHeight = listState.layoutInfo.viewportSize.height
                val centerOffset = if (vpHeight > 0) -(vpHeight / 3) else 0
                listState.scrollToItem(idx, scrollOffset = centerOffset)
                kotlinx.coroutines.delay(2200)
                if (highlightedMessageId == resolvedId) {
                    highlightedMessageId = null
                }
            }
        }
    }

    val jumpToQuotedMessage: (ChatMessage, AndroidParsedSpecialText) -> Unit = { source, parsed ->
        val placeholders = setOf("[图片]", "[视频]", "[语音]", "[表情]", "[链接]", "[位置]", "[转账]", "[文件]", "[小程序]", "[卡片]", "[引用消息]")
        val trimmedText = parsed.quotedText.trim()
        val usableText = trimmedText.takeIf { it.isNotEmpty() && it !in placeholders }
        val svr = parsed.refServerId?.trim()

        var localIdx = -1
        if (!svr.isNullOrEmpty() && svr != "0") {
            localIdx = messages.indexOfFirst { it.localId != source.localId && it.serverId.toString().trim() == svr }
        }
        if (localIdx < 0 && parsed.refCreateTime != null && parsed.refCreateTime > 0L) {
            val candidates = messages.withIndex().filter { (_, m) ->
                m.localId != source.localId && m.createTime == parsed.refCreateTime
            }
            if (candidates.isNotEmpty()) {
                localIdx = if (usableText != null && candidates.size > 1) {
                    val snippet = usableText.take(40)
                    candidates.firstOrNull { (_, m) -> m.content.contains(snippet) }?.index ?: candidates.first().index
                } else {
                    candidates.first().index
                }
            }
        }
        if (localIdx < 0 && parsed.refTimestampHint != null && parsed.refTimestampHint > 0L && parsed.refTimestampHint <= source.createTime + 60L) {
            val hint = parsed.refTimestampHint
            val candidates = messages.withIndex().filter { (_, m) ->
                if (m.localId == source.localId || m.createTime > source.createTime) return@filter false
                if (kotlin.math.abs(m.createTime - hint) > 60L) return@filter false
                val rType = parsed.refLocalType
                if (rType != null) {
                    if (rType == 43) m.localType == 43L || m.localType == 62L else m.localType == rType.toLong()
                } else true
            }
            localIdx = candidates.minByOrNull { (_, m) -> kotlin.math.abs(m.createTime - hint) }?.index ?: -1
        }

        if (localIdx >= 0) {
            val targetId = messages[localIdx].id
            highlightedMessageId = targetId
            scope.launch {
                val vpHeight = listState.layoutInfo.viewportSize.height
                val centerOffset = if (vpHeight > 0) -(vpHeight / 3) else 0
                listState.scrollToItem(localIdx, scrollOffset = centerOffset)
                kotlinx.coroutines.delay(2200)
                if (highlightedMessageId == targetId) {
                    highlightedMessageId = null
                }
            }
        } else {
            scope.launch {
                val found = withContext(Dispatchers.IO) {
                    db.fetchQuotedTarget(
                        session = session,
                        serverId = svr,
                        createTime = parsed.refCreateTime,
                        fallbackText = usableText,
                        beforeCreateTime = source.createTime,
                        excludeLocalId = source.localId,
                        refLocalType = parsed.refLocalType,
                        refTimestampHint = parsed.refTimestampHint,
                        refContentHint = parsed.refContentHint
                    )
                }
                if (found != null) {
                    jumpToMessage(found)
                } else {
                    android.widget.Toast.makeText(context, "未找到被引用的原始消息", android.widget.Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    LaunchedEffect(session.username) {
        isLoading = true
        hasInitialSettled = false
        val rows = withContext(Dispatchers.IO) { db.fetchMessages(session, limit = 80) }
        // reverseLayout = true naturally anchors index 0 (newest) at the bottom with zero scroll jump.
        messages = rows.asReversed()
        hasMoreOlder = rows.size == 80
        isLoading = false
        hasInitialSettled = true
    }

    LaunchedEffect(listState, session.username, hasInitialSettled, hasMoreOlder, isLoadingOlder, isLoading, messages.size) {
        snapshotFlow { listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.collect { maxVisibleIdx ->
            val remainingAbove = messages.lastIndex - maxVisibleIdx
            if (hasInitialSettled && !isLoading && !isLoadingOlder && hasMoreOlder && messages.isNotEmpty() && remainingAbove <= 25) {
                val oldest = messages.last()
                isLoadingOlder = true
                val older = withContext(Dispatchers.IO) {
                    db.fetchMessages(
                        session = session,
                        limit = 80,
                        beforeCreateTime = oldest.createTime,
                        beforeLocalId = oldest.localId
                    )
                }
                if (older.isEmpty()) {
                    hasMoreOlder = false
                } else {
                    val existingIds = messages.mapTo(HashSet(messages.size)) { it.id }
                    val uniqueOlder = older.asReversed().filter { it.id !in existingIds }
                    hasMoreOlder = older.size == 80 && uniqueOlder.isNotEmpty()
                    if (uniqueOlder.isNotEmpty()) {
                        // Appending to the tail of a reverseLayout list never shifts visible items.
                        messages = messages + uniqueOlder
                    }
                }
                isLoadingOlder = false
            }
        }
    }

    Scaffold(
        containerColor = pageBgColor,
        topBar = {
            CenterAlignedTopAppBar(
                colors = TopAppBarDefaults.centerAlignedTopAppBarColors(containerColor = pageBgColor),
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = "返回"
                        )
                    }
                },
                title = {
                    Text(
                        session.title,
                        fontSize = 16.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.clickable { showProfile = true }
                    )
                },
                actions = {
                    IconButton(onClick = {
                        searchNotice = null
                        showSearchDialog = true
                    }) {
                        Icon(Icons.Filled.Search, contentDescription = "搜索聊天记录")
                    }
                }
            )
        },
        bottomBar = {
            if (isMultiSelecting) {
                Surface(tonalElevation = 6.dp, shadowElevation = 6.dp) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        TextButton(onClick = {
                            isMultiSelecting = false
                            selectedMessageIds = emptySet()
                        }) {
                            Text("取消")
                        }
                        Text(
                            "已选 ${selectedMessageIds.size} 条",
                            fontSize = 13.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Button(
                            enabled = selectedMessageIds.isNotEmpty(),
                            onClick = {
                                val chosen = messages.filter { it.id in selectedMessageIds }
                                FavoritesStore.addMessages(context, session, chosen)
                                isMultiSelecting = false
                                selectedMessageIds = emptySet()
                                favoriteToast = "已收藏 ${chosen.size} 条消息"
                            }
                        ) {
                            Text("收藏所选")
                        }
                    }
                }
            }
        }
    ) { padding ->
        if (isLoading) {
            Box(modifier = Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
        } else {
            Box(modifier = Modifier.fillMaxSize().padding(padding)) {
                val scrollSpringOffset = remember { Animatable(0f) }
                val nestedSpringConnection = remember(scope) {
                    object : NestedScrollConnection {
                        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                            val dy = consumed.y
                            if (kotlin.math.abs(dy) > 0.5f) {
                                val target = (-dy * 0.22f + scrollSpringOffset.value * 0.55f).coerceIn(-18f, 18f)
                                scope.launch { scrollSpringOffset.snapTo(target) }
                            }
                            return Offset.Zero
                        }

                        override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                            scrollSpringOffset.animateTo(
                                targetValue = 0f,
                                animationSpec = spring(dampingRatio = 0.62f, stiffness = Spring.StiffnessMediumLow)
                            )
                            return Velocity.Zero
                        }
                    }
                }
                LaunchedEffect(listState.isScrollInProgress) {
                    if (!listState.isScrollInProgress && kotlin.math.abs(scrollSpringOffset.value) > 0.2f) {
                        scrollSpringOffset.animateTo(
                            targetValue = 0f,
                            animationSpec = spring(dampingRatio = 0.68f, stiffness = Spring.StiffnessMediumLow)
                        )
                    }
                }
                LazyColumn(
                    state = listState,
                    reverseLayout = true,
                    modifier = Modifier
                        .fillMaxSize()
                        .nestedScroll(nestedSpringConnection)
                        .padding(horizontal = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.Bottom),
                    contentPadding = PaddingValues(vertical = 10.dp)
                ) {
                    items(messages, key = { it.id }) { msg ->
                        val mediaFile = remember(msg.mediaPath) { db.resolveMediaFile(msg.mediaPath) }
                        val itemIndexFactor = remember(msg.id) { 0.45f + (abs(msg.localId % 5L).toFloat() * 0.14f) }
                        Box(
                            modifier = Modifier.graphicsLayer {
                                translationY = scrollSpringOffset.value * itemIndexFactor
                            }
                        ) {
                        MessageBubble(
                            db = db,
                            message = msg,
                            fontScale = fontScale,
                            outgoingBubbleColor = bubbleColor,
                            mediaFile = mediaFile,
                            isHighlighted = highlightedMessageId == msg.id,
                            isMultiSelecting = isMultiSelecting,
                            isSelected = msg.id in selectedMessageIds,
                            onToggleSelect = {
                                val next = selectedMessageIds.toMutableSet()
                                if (!next.add(msg.id)) next.remove(msg.id)
                                selectedMessageIds = next
                            },
                            onAddFavorite = {
                                FavoritesStore.addMessages(context, session, listOf(msg))
                                favoriteToast = "已添加到收藏夹"
                            },
                            onStartMultiSelect = {
                                isMultiSelecting = true
                                selectedMessageIds = setOf(msg.id)
                            },
                            onTapQuote = { parsed -> jumpToQuotedMessage(msg, parsed) },
                            onOpenImage = { previewImage = it },
                            onOpenVideo = { previewVideo = it },
                            onPlayVoice = { file ->
                                val playable = db.resolvePlayableFile(file) ?: return@MessageBubble
                                try {
                                    MediaPlayer().apply {
                                        setDataSource(playable.absolutePath)
                                        prepare()
                                        start()
                                    }
                                } catch (_: Exception) {
                                }
                            }
                        )
                        }
                    }
                }
                if (hasMoreOlder && isLoadingOlder && messages.isNotEmpty()) {
                    Surface(
                        shape = CircleShape,
                        tonalElevation = 4.dp,
                        shadowElevation = 4.dp,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = 8.dp)
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                            Spacer(modifier = Modifier.width(6.dp))
                            Text("正在加载更早消息...", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
    }

    if (showSearchDialog) {
        AlertDialog(
            onDismissRequest = { showSearchDialog = false },
            title = { Text("搜索聊天记录") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedTextField(
                        value = searchKeyword,
                        onValueChange = { kw ->
                            searchKeyword = kw
                            searchNotice = null
                            scope.launch {
                                val terms = kw.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
                                val res = withContext(Dispatchers.IO) {
                                    db.searchMessagesInSession(session, kw, limit = 500)
                                        .filter { msg ->
                                            if (msg.content.contains("<msg", ignoreCase = true) || msg.content.contains("<appmsg", ignoreCase = true) || msg.content.contains("<voipmsg", ignoreCase = true)) {
                                                val preview = androidSearchPreviewText(msg.content, msg.localType)
                                                terms.all { preview.contains(it, ignoreCase = true) }
                                            } else {
                                                true
                                            }
                                        }
                                }
                                searchResults = res
                            }
                        },
                        placeholder = { Text("输入关键词搜索消息") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedButton(
                        onClick = {
                            val cal = Calendar.getInstance()
                            DatePickerDialog(
                                context,
                                { _, year, month, dayOfMonth ->
                                    val chosen = Calendar.getInstance().apply {
                                        set(year, month, dayOfMonth, 0, 0, 0)
                                        set(Calendar.MILLISECOND, 0)
                                    }
                                    val tsSec = chosen.timeInMillis / 1000L
                                    scope.launch {
                                        val match = withContext(Dispatchers.IO) {
                                            db.fetchFirstMessageOnOrAfter(session, tsSec)
                                        }
                                        if (match != null) {
                                            jumpToMessage(match)
                                        } else {
                                            searchNotice = "未找到该日期附近的聊天记录"
                                        }
                                    }
                                },
                                cal.get(Calendar.YEAR),
                                cal.get(Calendar.MONTH),
                                cal.get(Calendar.DAY_OF_MONTH)
                            ).show()
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Icon(Icons.Filled.DateRange, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("按日期定位聊天内容")
                    }
                    searchNotice?.let {
                        Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.error)
                    }
                    if (searchResults.isNotEmpty()) {
                        Text(
                            "搜索到${searchResults.size}条记录",
                            fontSize = 12.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        HorizontalDivider(thickness = 0.5.dp)
                        LazyColumn(modifier = Modifier.heightIn(max = 260.dp)) {
                            items(searchResults, key = { it.id }) { item ->
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { jumpToMessage(item) }
                                        .padding(vertical = 8.dp)
                                ) {
                                    Text(
                                        dateFmt.format(Date(item.createTime * 1000L)),
                                        fontSize = 11.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                    Text(
                                        androidSearchPreviewText(item.content, item.localType),
                                        fontSize = 13.5.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                }
                                HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            }
                        }
                    } else if (searchKeyword.isNotBlank()) {
                        Text("未找到匹配的消息", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showSearchDialog = false }) { Text("关闭") }
            }
        )
    }

    if (showProfile) {
        val profile = remember(session.username) { db.fetchContactProfile(session) }
        val isGroupChat = session.username.endsWith("@chatroom")
        if (isGroupChat) {
            var groupMembers by remember(session.username) { mutableStateOf<List<GroupMember>>(emptyList()) }
            var isLoadingMembers by remember(session.username) { mutableStateOf(true) }
            var showAllMembers by remember(session.username) { mutableStateOf(false) }

            LaunchedEffect(session.username) {
                isLoadingMembers = true
                groupMembers = withContext(Dispatchers.IO) { db.fetchGroupMembers(session) }
                isLoadingMembers = false
            }

            AlertDialog(
                onDismissRequest = { showProfile = false },
                title = {
                    Text(
                        if (groupMembers.isNotEmpty()) "${profile.displayName}（${groupMembers.size}）"
                        else profile.displayName,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                },
                text = {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        when {
                            isLoadingMembers -> {
                                Box(
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp),
                                    contentAlignment = Alignment.Center
                                ) {
                                    CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp)
                                }
                            }
                            groupMembers.isEmpty() -> {
                                Text(
                                    "暂无群成员发言记录",
                                    fontSize = 13.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                            else -> {
                                val collapsedLimit = 20 // 4 rows x 5 columns
                                val visibleMembers = if (showAllMembers) groupMembers else groupMembers.take(collapsedLimit)
                                Column(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    visibleMembers.chunked(5).forEach { rowMembers ->
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                                        ) {
                                            rowMembers.forEach { member ->
                                                GroupMemberAvatarItem(
                                                    db = db,
                                                    member = member,
                                                    modifier = Modifier.weight(1f),
                                                    onClick = {
                                                        val target = db.sessions.firstOrNull {
                                                            it.username == member.username && !it.username.endsWith("@chatroom")
                                                        }
                                                        showProfile = false
                                                        if (target != null) {
                                                            onOpenSession(target)
                                                        } else {
                                                            selectedNonContactMember = member
                                                        }
                                                    }
                                                )
                                            }
                                            repeat(5 - rowMembers.size) {
                                                Spacer(modifier = Modifier.weight(1f))
                                            }
                                        }
                                    }
                                }
                                if (groupMembers.size > collapsedLimit) {
                                    Box(
                                        modifier = Modifier.fillMaxWidth(),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        TextButton(onClick = { showAllMembers = !showAllMembers }) {
                                            Text(
                                                if (showAllMembers) "收起" else "展开全部 ${groupMembers.size} 位成员",
                                                fontSize = 12.5.sp
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                        Text("群聊 ID：${profile.username}", fontSize = 12.5.sp)
                        Text("消息总数：${profile.totalMessages} 条", fontSize = 12.5.sp)
                        Text(
                            "文字 / 图片 / 视频 / 语音：${profile.textCount} / ${profile.imageCount} / ${profile.videoCount} / ${profile.voiceCount}",
                            fontSize = 12.5.sp
                        )
                    }
                },
                confirmButton = {
                    TextButton(onClick = { showProfile = false }) { Text("关闭") }
                }
            )
        } else {
            AlertDialog(
                onDismissRequest = { showProfile = false },
                title = { Text(profile.displayName) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("账号 ID：${profile.username}", fontSize = 13.sp)
                        Text("消息总数：${profile.totalMessages} 条", fontSize = 13.sp)
                        Text("文字 / 图片 / 视频 / 语音：${profile.textCount} / ${profile.imageCount} / ${profile.videoCount} / ${profile.voiceCount}", fontSize = 13.sp)
                    }
                },
                confirmButton = {
                    TextButton(onClick = { showProfile = false }) { Text("关闭") }
                }
            )
        }
    }

    selectedNonContactMember?.let { member ->
        AlertDialog(
            onDismissRequest = { selectedNonContactMember = null },
            title = { Text("个人资料") },
            text = {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    MemberAvatarCircle(
                        db = db,
                        member = member,
                        size = 64.dp,
                        fontSize = 24.sp
                    )
                    Text(
                        member.displayName,
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        if (member.isMe) "本人" else "非好友",
                        fontSize = 12.sp,
                        color = if (member.isMe) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text("账号 ID：${member.username}", fontSize = 13.sp)
                        Text("在本群发言：${member.messageCount} 条", fontSize = 13.sp)
                        Text("来源群聊：${session.title}", fontSize = 13.sp)
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { selectedNonContactMember = null }) { Text("关闭") }
            }
        )
    }

    if (showMediaOverview) {
        SessionMediaGridDialog(
            db = db,
            session = session,
            onDismiss = { showMediaOverview = false },
            onSelectMedia = { item ->
                // Keep media grid open underneath so closing preview returns straight back to grid
                if (item.isVideo) previewVideo = item.file else previewImage = item.file
            },
            onLocateInChat = { item ->
                showMediaOverview = false
                previewImage = null
                previewVideo = null
                val target = ChatMessage(
                    localId = item.localId,
                    serverId = item.serverId,
                    createTime = item.createTime,
                    sortSeq = 0L,
                    localType = if (item.isVideo) 43L else 3L,
                    isFromMe = false,
                    content = ""
                )
                jumpToMessage(target)
            }
        )
    }

    previewImage?.let { file ->
        FullScreenImageViewer(
            db = db,
            file = file,
            onDismiss = { previewImage = null }
        )
    }

    previewVideo?.let { file ->
        val playableVideo = remember(file.absolutePath) { db.resolvePlayableFile(file) }
        if (playableVideo != null) {
            Dialog(onDismissRequest = { previewVideo = null }) {
                AndroidView(
                    factory = { ctx ->
                        VideoView(ctx).apply {
                            setVideoPath(playableVideo.absolutePath)
                            start()
                        }
                    },
                    modifier = Modifier.fillMaxWidth().height(320.dp)
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageBubble(
    db: DatabaseManager,
    message: ChatMessage,
    fontScale: Float,
    outgoingBubbleColor: Color,
    mediaFile: File?,
    isHighlighted: Boolean = false,
    isMultiSelecting: Boolean = false,
    isSelected: Boolean = false,
    onToggleSelect: () -> Unit = {},
    onAddFavorite: () -> Unit = {},
    onStartMultiSelect: () -> Unit = {},
    onTapQuote: ((AndroidParsedSpecialText) -> Unit)? = null,
    onOpenImage: (File) -> Unit,
    onOpenVideo: (File) -> Unit,
    onPlayVoice: (File) -> Unit
) {
    val bgColor = if (message.isFromMe) outgoingBubbleColor else MaterialTheme.colorScheme.secondaryContainer
    val outgoingIsLight = ThemePalette.isLightColor(outgoingBubbleColor)
    val textColor = if (message.isFromMe) {
        if (outgoingIsLight) Color(0xFF111111) else Color.White
    } else MaterialTheme.colorScheme.onSecondaryContainer
    var showActionMenu by remember { mutableStateOf(false) }

    Box(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (isHighlighted) {
                        Modifier
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color(0xFFFFD60A).copy(alpha = 0.25f))
                            .padding(vertical = 2.dp)
                    } else if (isSelected) {
                        Modifier
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color(0xFF007AFF).copy(alpha = 0.14f))
                            .padding(vertical = 2.dp)
                    } else Modifier
                )
                .combinedClickable(
                    onClick = { if (isMultiSelecting) onToggleSelect() },
                    onLongClick = { if (!isMultiSelecting) showActionMenu = true }
                ),
            horizontalArrangement = when {
                message.kind == MessageKind.SYSTEM -> Arrangement.Center
                message.isFromMe -> Arrangement.End
                else -> Arrangement.Start
            },
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (isMultiSelecting) {
                Box(
                    modifier = Modifier
                        .padding(end = 8.dp)
                        .size(22.dp)
                        .clip(CircleShape)
                        .clickable { onToggleSelect() },
                    contentAlignment = Alignment.Center
                ) {
                    if (isSelected) {
                        Icon(
                            imageVector = Icons.Filled.CheckCircle,
                            contentDescription = "已选择",
                            tint = Color(0xFF007AFF),
                            modifier = Modifier.size(22.dp)
                        )
                    } else {
                        Box(
                            modifier = Modifier
                                .size(19.dp)
                                .border(1.8.dp, MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f), CircleShape)
                        )
                    }
                }
            }
            when (message.kind) {
            MessageKind.SYSTEM -> {
                Text(
                    cleanAndroidSystemMessage(message.content).ifBlank { "系统消息" },
                    fontSize = (12f * fontScale).sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp, vertical = 4.dp)
                )
            }
            MessageKind.EMOJI -> {
                EmojiStickerBubble(db = db, mediaFile = mediaFile, rawContent = message.content)
            }
            MessageKind.IMAGE -> {
                if (message.isEmojiSticker) {
                    EmojiStickerBubble(db = db, mediaFile = mediaFile, rawContent = message.content)
                } else {
                    Box(
                        modifier = Modifier
                            .size(204.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(Color.Gray.copy(alpha = 0.2f))
                            .clickable(enabled = mediaFile != null) { mediaFile?.let(onOpenImage) },
                        contentAlignment = Alignment.Center
                    ) {
                        val fileKey = mediaFile?.absolutePath?.let { "$it|960" }
                        var bmp by remember(fileKey) {
                            mutableStateOf(fileKey?.let { ChatBitmapCache.get(it) })
                        }
                        LaunchedEffect(fileKey) {
                            if (bmp == null && mediaFile != null && fileKey != null) {
                                val loaded = withContext(Dispatchers.IO) {
                                    val bytes = db.loadDecryptedBytes(mediaFile) ?: return@withContext null
                                    decodeThumbnailBitmap(bytes, maxPixelSize = 960)?.also {
                                        ChatBitmapCache.put(fileKey, it)
                                    }
                                }
                                bmp = loaded
                            }
                        }
                        val currentBmp = bmp
                        if (currentBmp != null) {
                            Image(bitmap = currentBmp.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                        } else if (mediaFile == null) {
                            Text("图片未找到", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
            MessageKind.VIDEO -> {
                Box(
                    modifier = Modifier
                        .width(210.dp)
                        .height(145.dp)
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.Black.copy(alpha = 0.85f))
                        .clickable(enabled = mediaFile != null) { mediaFile?.let(onOpenVideo) },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Filled.PlayArrow, contentDescription = "播放视频", tint = Color.White, modifier = Modifier.size(44.dp))
                }
            }
            MessageKind.VOICE -> {
                var showTranscript by remember(message.id) { mutableStateOf(false) }
                val embeddedTranscript = remember(message.content) {
                    val s = message.content.indexOf("<voicetrans>")
                    if (s < 0) null else {
                        val e = message.content.indexOf("</voicetrans>", s + 12)
                        if (e < 0) null else {
                            var v = message.content.substring(s + 12, e)
                            val cs = v.indexOf("<![CDATA[")
                            if (cs >= 0) {
                                val ce = v.indexOf("]]>", cs + 9)
                                if (ce >= 0) v = v.substring(cs + 9, ce)
                            }
                            v.trim().takeIf { it.isNotEmpty() }
                        }
                    }
                }
                Column(
                    horizontalAlignment = if (message.isFromMe) Alignment.End else Alignment.Start,
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        if (message.isFromMe) {
                            Surface(
                                shape = CircleShape,
                                color = MaterialTheme.colorScheme.surfaceVariant,
                                modifier = Modifier.clickable { showTranscript = !showTranscript }
                            ) {
                                Text(
                                    if (showTranscript) "收起" else "转文字",
                                    fontSize = 10.5.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                                )
                            }
                        }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(18.dp))
                                .background(bgColor)
                                .clickable(enabled = mediaFile != null) { mediaFile?.let(onPlayVoice) }
                                .padding(horizontal = 14.dp, vertical = 10.dp)
                        ) {
                            Text(if (mediaFile != null) "▶ 语音消息" else "语音未找到", color = textColor, fontSize = (15f * fontScale).sp)
                        }
                        if (!message.isFromMe) {
                            Surface(
                                shape = CircleShape,
                                color = MaterialTheme.colorScheme.surfaceVariant,
                                modifier = Modifier.clickable { showTranscript = !showTranscript }
                            ) {
                                Text(
                                    if (showTranscript) "收起" else "转文字",
                                    fontSize = 10.5.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                                )
                            }
                        }
                    }
                    if (showTranscript) {
                        val ctx = LocalContext.current
                        val downloadedAsr = remember { TimeTravelModels.getDownloadedAsrFile(ctx) }
                        val selectedAsr = remember { TimeTravelModels.selectedAsrModel(ctx)?.name ?: "未选择离线 ASR 模型" }
                        var localTranscript by remember(message.id) { mutableStateOf<String?>(null) }
                        var transcriptError by remember(message.id) { mutableStateOf<String?>(null) }
                        var isTranscribing by remember(message.id) { mutableStateOf(false) }

                        LaunchedEffect(showTranscript, message.id, downloadedAsr) {
                            if (!showTranscript || embeddedTranscript != null || localTranscript != null || isTranscribing) return@LaunchedEffect
                            if (mediaFile == null || downloadedAsr.isBlank() || !WhisperBridge.isAvailable()) return@LaunchedEffect
                            val modelFile = File(TimeTravelModels.modelsDir(ctx), downloadedAsr)
                            isTranscribing = true
                            transcriptError = null
                            val res = withContext(Dispatchers.IO) {
                                WhisperBridge.transcribe(mediaFile, modelFile, "zh")
                            }
                            isTranscribing = false
                            res.onSuccess { localTranscript = it }
                                .onFailure { transcriptError = it.localizedMessage ?: "离线转写失败" }
                        }

                        val displayTranscript = when {
                            embeddedTranscript != null -> embeddedTranscript
                            localTranscript != null -> localTranscript!!
                            isTranscribing -> "正在使用本地模型「$downloadedAsr」转写语音…"
                            transcriptError != null -> "转写失败：$transcriptError"
                            downloadedAsr.isNotBlank() && !WhisperBridge.isAvailable() ->
                                "已检测到本地语音转写模型「$downloadedAsr」，但当前安装包尚未集成 libwhisper.so。请在 Mac 运行 android/scripts/build_whisper_ndk.sh 后重新打包。"
                            downloadedAsr.isNotBlank() && mediaFile == null ->
                                "未找到本地语音音频文件，无法执行离线转写。"
                            else ->
                                "此条语音无内嵌转写文本，且尚未下载启用本地转写模型。可在「设置 → 时间旅行 → 语音转文字模型（ASR）」下载（当前选中：$selectedAsr）。"
                        }
                        Surface(
                            shape = RoundedCornerShape(12.dp),
                            color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.85f),
                            modifier = Modifier.widthIn(max = 250.dp)
                        ) {
                            Text(
                                text = displayTranscript,
                                fontSize = (12.5f * fontScale).sp,
                                color = if (embeddedTranscript != null) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)
                            )
                        }
                    }
                }
            }
            else -> {
                val context = LocalContext.current
                val fileInfo = remember(message.id, mediaFile?.absolutePath) {
                    parseAndroidFileAttachment(message, mediaFile)
                }
                val parsed = remember(message.content, message.localType) { parseAndroidSpecialText(message.content, message.localType) }
                if (fileInfo != null) {
                    FileAttachmentBubble(
                        info = fileInfo,
                        isFromMe = message.isFromMe,
                        outgoingIsLight = outgoingIsLight,
                        bgColor = bgColor,
                        textColor = textColor,
                        fontScale = fontScale,
                        onClick = {
                            fileInfo.file?.let { f ->
                                openAttachmentFile(context, db, f, fileInfo.fileExtension)
                            }
                        }
                    )
                } else if (parsed.isTransfer) {
                    val subColor = textColor.copy(alpha = 0.84f)
                    val badgeColor = when (parsed.transferDirection) {
                        "returned" -> Color(0xFF8E8E93)
                        else -> Color(0xFFFA9D3B)
                    }
                    val badgeSymbol = when (parsed.transferDirection) {
                        "received" -> "↙"
                        "sent" -> "↗"
                        "returned" -> "↩"
                        else -> "⇄"
                    }
                    Row(
                        modifier = Modifier
                            .widthIn(max = 280.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(bgColor)
                            .then(
                                if (message.isFromMe && outgoingIsLight)
                                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(16.dp))
                                else if (!message.isFromMe)
                                    Modifier.border(0.9.dp, Color(0xFFFA9D3B).copy(alpha = 0.32f), RoundedCornerShape(16.dp))
                                else Modifier
                            )
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .background(badgeColor, CircleShape),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                badgeSymbol,
                                color = Color.White,
                                fontSize = 17.sp,
                                fontWeight = FontWeight.Bold
                            )
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                parsed.title.ifEmpty { "转账" },
                                color = textColor,
                                fontSize = (14.5f * fontScale).sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                parsed.transferSubtitle,
                                color = subColor,
                                fontSize = (13.5f * fontScale).sp,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                } else if (parsed.isRedPacket) {
                    val subColor = textColor.copy(alpha = 0.84f)
                    val badgeColor = Color(0xFFE05A47)
                    Row(
                        modifier = Modifier
                            .widthIn(max = 280.dp)
                            .clip(RoundedCornerShape(16.dp))
                            .background(bgColor)
                            .then(
                                if (message.isFromMe && outgoingIsLight)
                                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(16.dp))
                                else if (!message.isFromMe)
                                    Modifier.border(0.9.dp, badgeColor.copy(alpha = 0.34f), RoundedCornerShape(16.dp))
                                else Modifier
                            )
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .background(badgeColor, CircleShape),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                "🧧",
                                fontSize = 17.sp
                            )
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                parsed.title.ifEmpty { "红包" },
                                color = textColor,
                                fontSize = (14.5f * fontScale).sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            if (parsed.redPacketSubtitle.isNotEmpty()) {
                                Text(
                                    parsed.redPacketSubtitle,
                                    color = subColor,
                                    fontSize = (13.5f * fontScale).sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                } else if (parsed.quotedText.isNotEmpty()) {
                    val subColor = textColor.copy(alpha = 0.78f)
                    val barColor = if (message.isFromMe) textColor.copy(alpha = 0.55f) else Color.Gray.copy(alpha = 0.55f)
                    val quoteBg = if (message.isFromMe) Color.White.copy(alpha = 0.14f) else Color.Black.copy(alpha = 0.06f)
                    Column(
                        modifier = Modifier
                            .widthIn(max = 280.dp)
                            .clip(RoundedCornerShape(18.dp))
                            .background(bgColor)
                            .then(
                                if (message.isFromMe && outgoingIsLight)
                                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(18.dp))
                                else Modifier
                            )
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(quoteBg)
                                .then(
                                    if (onTapQuote != null) Modifier.clickable { onTapQuote(parsed) }
                                    else Modifier
                                )
                                .padding(horizontal = 8.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(2.5.dp)
                                    .height(16.dp)
                                    .background(barColor, RoundedCornerShape(1.5.dp))
                            )
                            Text(
                                parsed.quotedText,
                                color = subColor,
                                fontSize = (12.5f * fontScale).sp,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (parsed.replyText.isNotEmpty()) {
                            Text(
                                parsed.replyText,
                                color = textColor,
                                fontSize = (15.5f * fontScale).sp
                            )
                        }
                    }
                } else if (parsed.linkUrl != null) {
                    val urlStr = parsed.linkUrl
                    val subColor = textColor.copy(alpha = 0.78f)
                    Box(
                        modifier = Modifier
                            .widthIn(max = 280.dp)
                            .clip(RoundedCornerShape(18.dp))
                            .background(bgColor)
                            .then(
                                if (message.isFromMe && outgoingIsLight)
                                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(18.dp))
                                else Modifier
                            )
                            .clickable {
                                try {
                                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(urlStr)))
                                } catch (_: Exception) {
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 10.dp)
                    ) {
                        Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(if (message.isFromMe) Color.White.copy(alpha = 0.18f) else MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(
                                    Icons.Filled.LocationOn,
                                    contentDescription = null,
                                    tint = if (message.isFromMe) textColor else MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(
                                    parsed.title,
                                    color = textColor,
                                    fontSize = (15f * fontScale).sp,
                                    fontWeight = FontWeight.SemiBold
                                )
                                if (parsed.details.isNotEmpty()) {
                                    Text(
                                        parsed.details,
                                        color = subColor,
                                        fontSize = (12.5f * fontScale).sp
                                    )
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Text(
                                        parsed.hostLabel,
                                        color = subColor,
                                        fontSize = 11.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f, fill = false)
                                    )
                                    Text(
                                        "浏览器打开 ↗",
                                        color = if (message.isFromMe) textColor.copy(alpha = 0.95f) else MaterialTheme.colorScheme.primary,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.Medium
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Box(
                        modifier = Modifier
                            .widthIn(max = 280.dp)
                            .clip(RoundedCornerShape(18.dp))
                            .background(bgColor)
                            .then(
                                if (message.isFromMe && outgoingIsLight)
                                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(18.dp))
                                else Modifier
                            )
                            .padding(horizontal = 14.dp, vertical = 9.dp)
                    ) {
                        Text(parsed.displayText.ifBlank { "[不支持的消息]" }, color = textColor, fontSize = (15.5f * fontScale).sp)
                    }
                }
            }
        }
        }
        DropdownMenu(
            expanded = showActionMenu,
            onDismissRequest = { showActionMenu = false }
        ) {
            DropdownMenuItem(
                text = { Text("添加到收藏夹") },
                onClick = {
                    showActionMenu = false
                    onAddFavorite()
                }
            )
            DropdownMenuItem(
                text = { Text("多选收藏") },
                onClick = {
                    showActionMenu = false
                    onStartMultiSelect()
                }
            )
        }
    }
}

@Composable
private fun EmojiStickerBubble(
    db: DatabaseManager,
    mediaFile: File?,
    rawContent: String = ""
) {
    val context = LocalContext.current
    val cachedRemoteFile = remember(mediaFile?.absolutePath, rawContent) {
        if (mediaFile == null && rawContent.isNotBlank()) {
            RemoteEmojiFetcher.cachedFile(context, rawContent)
        } else {
            null
        }
    }
    val effectiveFile = mediaFile ?: cachedRemoteFile
    val isGif = effectiveFile?.name?.lowercase()?.let { it.endsWith(".gif") || it.endsWith(".gif.enc") } == true
    val isWebp = effectiveFile?.name?.lowercase()?.endsWith(".webp") == true
    Box(
        modifier = Modifier
            .sizeIn(maxWidth = 152.dp, maxHeight = 152.dp)
            .clip(RoundedCornerShape(12.dp)),
        contentAlignment = Alignment.Center
    ) {
        if (effectiveFile == null) {
            Box(
                modifier = Modifier
                    .background(MaterialTheme.colorScheme.secondaryContainer, RoundedCornerShape(16.dp))
                    .padding(horizontal = 14.dp, vertical = 10.dp)
            ) {
                Text(
                    "表情未找到",
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        } else if (mediaFile == null) {
            if (isGif || isWebp) {
                AndroidView(
                    factory = { ctx ->
                        ImageView(ctx).apply {
                            adjustViewBounds = true
                            scaleType = ImageView.ScaleType.FIT_CENTER
                            try {
                                val source = ImageDecoder.createSource(effectiveFile)
                                val drawable = ImageDecoder.decodeDrawable(source)
                                setImageDrawable(drawable)
                                if (drawable is AnimatedImageDrawable) drawable.start()
                            } catch (_: Exception) {
                            }
                        }
                    },
                    modifier = Modifier.sizeIn(maxWidth = 152.dp, maxHeight = 152.dp)
                )
            } else {
                AndroidView(
                    factory = { ctx ->
                        ImageView(ctx).apply {
                            adjustViewBounds = true
                            scaleType = ImageView.ScaleType.FIT_CENTER
                            try {
                                val bmp = BitmapFactory.decodeFile(effectiveFile.absolutePath)
                                if (bmp != null) setImageBitmap(bmp)
                            } catch (_: Exception) {
                            }
                        }
                    },
                    modifier = Modifier.sizeIn(maxWidth = 152.dp, maxHeight = 152.dp)
                )
            }
        } else if (isGif) {
            val playable = remember(mediaFile.absolutePath) { db.resolvePlayableFile(mediaFile) }
            if (playable != null) {
                AndroidView(
                    factory = { ctx ->
                        ImageView(ctx).apply {
                            adjustViewBounds = true
                            scaleType = ImageView.ScaleType.FIT_CENTER
                            try {
                                val source = ImageDecoder.createSource(playable)
                                val drawable = ImageDecoder.decodeDrawable(source)
                                setImageDrawable(drawable)
                                if (drawable is AnimatedImageDrawable) drawable.start()
                            } catch (_: Exception) {
                            }
                        }
                    },
                    modifier = Modifier.sizeIn(maxWidth = 152.dp, maxHeight = 152.dp)
                )
            }
        } else {
            val emojiKey = "${mediaFile.absolutePath}|emoji"
            var bmp by remember(emojiKey) { mutableStateOf(ChatBitmapCache.get(emojiKey)) }
            LaunchedEffect(emojiKey) {
                if (bmp == null) {
                    val loaded = withContext(Dispatchers.IO) {
                        val bytes = db.loadDecryptedBytes(mediaFile) ?: return@withContext null
                        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.also {
                            ChatBitmapCache.put(emojiKey, it)
                        }
                    }
                    bmp = loaded
                }
            }
            val currentBmp = bmp
            if (currentBmp != null) {
                Image(
                    bitmap = currentBmp.asImageBitmap(),
                    contentDescription = "表情",
                    modifier = Modifier.sizeIn(maxWidth = 152.dp, maxHeight = 152.dp),
                    contentScale = ContentScale.Fit
                )
            }
        }
    }
}

private object ChatBitmapCache {
    private const val MAX_CACHE_BYTES = 48 * 1024 * 1024
    private val cache = object : LruCache<String, Bitmap>(MAX_CACHE_BYTES) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.byteCount
    }

    fun get(key: String): Bitmap? = cache.get(key)

    fun put(key: String, bitmap: Bitmap) {
        if (bitmap.byteCount > 0 && bitmap.byteCount <= MAX_CACHE_BYTES / 4) {
            cache.put(key, bitmap)
        }
    }
}


private fun decodeFullBitmap(bytes: ByteArray): Bitmap? {
    return try {
        val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
        ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.isMutableRequired = false
        }
    } catch (_: Exception) {
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }
}

private fun decodeThumbnailBitmap(bytes: ByteArray, maxPixelSize: Int = 960): Bitmap? {
    return try {
        val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
        ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            val maxDim = maxOf(info.size.width, info.size.height)
            if (maxDim > maxPixelSize) {
                val ratio = maxPixelSize.toFloat() / maxDim.toFloat()
                decoder.setTargetSize(
                    (info.size.width * ratio).roundToInt().coerceAtLeast(1),
                    (info.size.height * ratio).roundToInt().coerceAtLeast(1)
                )
            }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
    } catch (_: Exception) {
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }
}

@Composable
private fun FullScreenImageViewer(
    db: DatabaseManager,
    file: File,
    onDismiss: () -> Unit
) {
    var bmp by remember(file.absolutePath) { mutableStateOf<Bitmap?>(null) }
    var isLoading by remember(file.absolutePath) { mutableStateOf(true) }
    var scale by remember(file.absolutePath) { mutableFloatStateOf(1f) }
    var offsetX by remember(file.absolutePath) { mutableFloatStateOf(0f) }
    var offsetY by remember(file.absolutePath) { mutableFloatStateOf(0f) }
    var showChrome by remember { mutableStateOf(true) }

    LaunchedEffect(file.absolutePath) {
        isLoading = true
        val loaded = withContext(Dispatchers.IO) {
            db.loadDecryptedBytes(file)?.let { decodeFullBitmap(it) }
        }
        bmp = loaded
        isLoading = false
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .pointerInput(Unit) {
                    detectTapGestures(
                        onTap = { showChrome = !showChrome },
                        onDoubleTap = {
                            if (scale > 1.05f) {
                                scale = 1f
                                offsetX = 0f
                                offsetY = 0f
                            } else {
                                scale = 2.5f
                            }
                        }
                    )
                }
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        val nextScale = (scale * zoom).coerceIn(1f, 4.5f)
                        scale = nextScale
                        if (nextScale > 1.05f) {
                            offsetX += pan.x
                            offsetY += pan.y
                        } else {
                            offsetX = 0f
                            offsetY = 0f
                        }
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            val loaded = bmp
            when {
                loaded != null -> {
                    Image(
                        bitmap = loaded.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer(
                                scaleX = scale,
                                scaleY = scale,
                                translationX = offsetX,
                                translationY = offsetY
                            )
                    )
                }
                isLoading -> CircularProgressIndicator(color = Color.White)
                else -> Text("无法加载图片", color = Color.White.copy(alpha = 0.8f))
            }

            if (showChrome) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.TopCenter)
                        .padding(horizontal = 16.dp, vertical = 20.dp),
                    horizontalArrangement = Arrangement.Start
                ) {
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(40.dp)
                            .background(Color.White.copy(alpha = 0.2f), CircleShape)
                    ) {
                        Icon(Icons.Filled.Close, contentDescription = "关闭", tint = Color.White)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
private fun SessionMediaGridDialog(
    db: DatabaseManager,
    session: ChatSession,
    onDismiss: () -> Unit,
    onSelectMedia: (MediaItem) -> Unit,
    onLocateInChat: (MediaItem) -> Unit
) {
    var allItems by remember(session.username) { mutableStateOf<List<MediaItem>>(emptyList()) }
    var isLoading by remember(session.username) { mutableStateOf(true) }
    var filter by remember { mutableIntStateOf(0) } // 0: 全部, 1: 图片, 2: 视频
    var menuTarget by remember { mutableStateOf<MediaItem?>(null) }

    LaunchedEffect(session.username) {
        isLoading = true
        val loaded = withContext(Dispatchers.IO) { db.fetchAllMedia(session) }
        allItems = loaded.reversed()
        isLoading = false
    }

    val filtered = remember(allItems, filter) {
        when (filter) {
            1 -> allItems.filter { !it.isVideo }
            2 -> allItems.filter { it.isVideo }
            else -> allItems
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            topBar = {
                TopAppBar(
                    title = { Text("${session.title} · 媒体", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    navigationIcon = {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Filled.Close, contentDescription = "关闭")
                        }
                    }
                )
            }
        ) { padding ->
            Column(modifier = Modifier.fillMaxSize().padding(padding)) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    listOf("全部", "图片", "视频").forEachIndexed { idx, label ->
                        FilterChip(
                            selected = filter == idx,
                            onClick = { filter = idx },
                            label = { Text(label) }
                        )
                    }
                }
                when {
                    isLoading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                    filtered.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Text("暂无媒体文件", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    else -> {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(3),
                            modifier = Modifier.fillMaxSize(),
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp)
                        ) {
                            gridItems(filtered, key = { it.id }) { item ->
                                Box(
                                    modifier = Modifier
                                        .aspectRatio(1f)
                                        .background(Color.Gray.copy(alpha = 0.2f))
                                        .combinedClickable(
                                            onClick = { onSelectMedia(item) },
                                            onLongClick = { menuTarget = item }
                                        ),
                                    contentAlignment = Alignment.Center
                                ) {
                                    if (item.isVideo) {
                                        Box(
                                            modifier = Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.78f)),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(Icons.Filled.PlayArrow, contentDescription = "视频", tint = Color.White, modifier = Modifier.size(32.dp))
                                        }
                                    } else {
                                        var thumb by remember(item.file.absolutePath) { mutableStateOf<Bitmap?>(null) }
                                        LaunchedEffect(item.file.absolutePath) {
                                            thumb = withContext(Dispatchers.IO) {
                                                db.loadDecryptedBytes(item.file)?.let { decodeThumbnailBitmap(it, maxPixelSize = 320) }
                                            }
                                        }
                                        thumb?.let {
                                            Image(bitmap = it.asImageBitmap(), contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                                        }
                                    }
                                    DropdownMenu(
                                        expanded = menuTarget?.id == item.id,
                                        onDismissRequest = { menuTarget = null }
                                    ) {
                                        DropdownMenuItem(
                                            text = { Text("定位到聊天位置") },
                                            leadingIcon = {
                                                Icon(Icons.Filled.LocationOn, contentDescription = null)
                                            },
                                            onClick = {
                                                menuTarget = null
                                                onLocateInChat(item)
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}


private data class AndroidParsedSpecialText(
    val displayText: String,
    val title: String = "",
    val details: String = "",
    val linkUrl: String? = null,
    val hostLabel: String = "",
    val quotedText: String = "",
    val replyText: String = "",
    val refServerId: String? = null,
    val refCreateTime: Long? = null,
    val refLocalType: Int? = null,
    val refTimestampHint: Long? = null,
    val refContentHint: String? = null,
    val isTransfer: Boolean = false,
    val transferDirection: String = "unknown",
    val transferSubtitle: String = "",
    val isRedPacket: Boolean = false,
    val redPacketSubtitle: String = ""
)

private fun androidSearchPreviewText(raw: String, localType: Long = 0L): String {
    val parsed = parseAndroidSpecialText(raw, localType)
    if (parsed.isTransfer) {
        return "${parsed.title.ifEmpty { "转账" }} · ${parsed.transferSubtitle}"
    }
    if (parsed.isRedPacket) {
        return if (parsed.redPacketSubtitle.isNotEmpty()) "${parsed.title.ifEmpty { "红包" }} · ${parsed.redPacketSubtitle}" else parsed.title.ifEmpty { "红包" }
    }
    if (parsed.quotedText.isNotEmpty()) {
        val reply = parsed.replyText.trim()
        val quoted = parsed.quotedText.trim()
        return if (reply.isNotEmpty()) "$reply（引用：$quoted）" else quoted
    }
    if (parsed.linkUrl != null) {
        return if (parsed.details.isNotEmpty()) "${parsed.title} · ${parsed.details}" else parsed.title
    }
    if (raw.contains("<img", ignoreCase = true) || raw.contains("_wc_custom_link_", ignoreCase = true)) {
        return cleanAndroidSystemMessage(raw)
    }
    return parsed.displayText
}

private fun extractAndroidCdnTimestamp(xml: String): Long? {
    val attrNames = listOf("cdnthumburl", "cdnmidimgurl", "cdnbigimgurl", "cdnvideourl")
    val hexRegex = Regex("0204([0-9a-fA-F]{8})04")
    for (attr in attrNames) {
        val attrVal = Regex("\\b$attr\\s*=\\s*\"([^\"]*)\"", RegexOption.IGNORE_CASE).find(xml)?.groupValues?.getOrNull(1) ?: continue
        val hex = hexRegex.find(attrVal)?.groupValues?.getOrNull(1) ?: continue
        val ts = hex.toLongOrNull(16) ?: continue
        if (ts in 1_350_000_000L..2_100_000_000L) return ts
    }
    return null
}

private fun cleanAndroidSystemMessage(raw: String): String {
    if (!raw.contains('<')) return raw
    val opts = setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL)
    var text = Regex("<img\\b[^>]*?/?>", opts).replace(raw, "")
    text = Regex("<_wc_custom_link_\\b[^>]*>(.*?)</\\s*_wc_custom_link_\\s*>", opts).replace(text, "$1")
    text = Regex("<[^>]+>", opts).replace(text, "")
    text = decodeAndroidXmlEntities(text)
    return Regex("\\s+").replace(text, " ").trim()
}

private fun decodeAndroidXmlEntities(str: String): String = str
    .replace("&amp;", "&")
    .replace("&lt;", "<")
    .replace("&gt;", ">")
    .replace("&quot;", "\"")
    .replace("&apos;", "'")

private fun parseAndroidSpecialText(raw: String, localType: Long = 0L): AndroidParsedSpecialText {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return AndroidParsedSpecialText("")
    val lower = trimmed.lowercase()
    val msgStart = lower.indexOf("<msg")
    val msgEnd = lower.lastIndexOf("</msg>")
    if (msgStart >= 0 && msgEnd > msgStart) {
        val xmlBlock = trimmed.substring(msgStart, msgEnd + 6)
        val xmlLower = xmlBlock.lowercase()
        val rawAfter = trimmed.substring(msgEnd + 6).trim()
        var reply = replaceWeChatEmojis(rawAfter)
        val outerWithoutRefer = Regex("<refermsg\\b[^>]*>.*?</refermsg>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
            .replace(xmlBlock, "")
        val outerTitle = Regex("<title\\b[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
            .find(outerWithoutRefer)?.groupValues?.getOrNull(1)
            ?.let { decodeAndroidXmlEntities(it).replace("<![CDATA[", "").replace("]]>", "").trim() }
            ?.takeIf { it.isNotEmpty() }
        var quoted = ""
        var refServerId: String? = null
        var refCreateTime: Long? = null
        var refType: String? = null
        var refLocalType: Int? = null
        var refTimestampHint: Long? = null
        var refContentHint: String? = null
        val referMatch = Regex("<refermsg\\b[^>]*>(.*?)</refermsg>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL)).find(xmlBlock)
        val referBody = referMatch?.groupValues?.getOrNull(1)
        if (referBody != null) {
            val typeRaw = Regex("<type\\b[^>]*>\\s*(?:<!\\[CDATA\\[(.*?)\\]\\]>|([^<]*))\\s*</type>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                .find(referBody)?.let { m -> m.groupValues[1].ifEmpty { m.groupValues[2] } }
            refType = typeRaw?.trim()?.takeIf { it.isNotEmpty() }
            refLocalType = when (refType) {
                "3" -> 3
                "43", "62" -> 43
                "34" -> 34
                "47" -> 47
                "48" -> 48
                "49" -> 49
                else -> null
            }
            val svrRaw = Regex("<svrid\\b[^>]*>\\s*(?:<!\\[CDATA\\[(.*?)\\]\\]>|([^<]*))\\s*</svrid>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                .find(referBody)?.let { m -> m.groupValues[1].ifEmpty { m.groupValues[2] } }
            val svrClean = svrRaw?.trim().orEmpty()
            if (svrClean.isNotEmpty() && svrClean != "0") {
                refServerId = svrClean
            }
            val ctRaw = Regex("<createtime\\b[^>]*>\\s*(?:<!\\[CDATA\\[(\\d+)\\]\\]>|(\\d+))\\s*</createtime>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                .find(referBody)?.let { m -> m.groupValues[1].ifEmpty { m.groupValues[2] } }
            refCreateTime = ctRaw?.toLongOrNull()?.takeIf { it > 0L }
        }
        val refContent = referBody?.let { ref ->
            Regex("<content\\b[^>]*>(.*?)</content>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL)).find(ref)?.groupValues?.getOrNull(1)
        }
        if (!refContent.isNullOrBlank()) {
            val decoded = decodeAndroidXmlEntities(refContent).trim()
            val decodedLower = decoded.lowercase()
            quoted = when {
                !decoded.startsWith("<msg") && !decoded.startsWith("<?xml") -> decoded
                decodedLower.contains("<img") -> "[图片]"
                decodedLower.contains("<videomsg") -> "[视频]"
                decodedLower.contains("<voicemsg") -> "[语音]"
                decodedLower.contains("<emoji") -> "[表情]"
                decodedLower.contains("<location") -> "[位置]"
                decodedLower.contains("<appmsg") -> {
                    val innerTitle = Regex("<title\\b[^>]*>(.*?)</title>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
                        .find(decoded)?.groupValues?.getOrNull(1)
                        ?.let { decodeAndroidXmlEntities(it).replace("<![CDATA[", "").replace("]]>", "").trim() }
                    if (!innerTitle.isNullOrEmpty()) innerTitle else "[链接]"
                }
                else -> ""
            }
        }
        if (quoted.isEmpty() && refType != null) {
            quoted = when (refType) {
                "3" -> "[图片]"
                "43", "62" -> "[视频]"
                "34" -> "[语音]"
                "47" -> "[表情]"
                "48" -> "[位置]"
                "49" -> "[链接]"
                else -> ""
            }
        }
        if (reply.isEmpty() && outerTitle != null) {
            reply = replaceWeChatEmojis(outerTitle)
        } else if (quoted.isEmpty() && outerTitle != null) {
            quoted = outerTitle
        }
        if (refServerId == null && refCreateTime == null) {
            when {
                xmlLower.contains("<img ") || xmlLower.contains("<img>") -> {
                    if (refLocalType == null) refLocalType = 3
                    if (refTimestampHint == null) refTimestampHint = extractAndroidCdnTimestamp(xmlBlock)
                }
                xmlLower.contains("<videomsg") -> {
                    if (refLocalType == null) refLocalType = 43
                    if (refTimestampHint == null) refTimestampHint = extractAndroidCdnTimestamp(xmlBlock)
                }
                xmlLower.contains("<emoji") -> {
                    if (refLocalType == null) refLocalType = 47
                    if (refContentHint == null) {
                        refContentHint = Regex("<emoji\\b[^>]*\\bmd5\\s*=\\s*\"([^\"]+)\"", RegexOption.IGNORE_CASE)
                            .find(xmlBlock)?.groupValues?.getOrNull(1)
                    }
                }
                xmlLower.contains("<location") -> {
                    if (refLocalType == null) refLocalType = 48
                    if (refContentHint == null) {
                        val locTag = Regex("<location\\b[^>]*>", RegexOption.IGNORE_CASE).find(xmlBlock)?.value
                        if (locTag != null) {
                            refContentHint = Regex("\\bpoiname\\s*=\\s*\"([^\"]+)\"", RegexOption.IGNORE_CASE).find(locTag)?.groupValues?.getOrNull(1)?.let(::decodeAndroidXmlEntities)
                                ?: Regex("\\blabel\\s*=\\s*\"([^\"]+)\"", RegexOption.IGNORE_CASE).find(locTag)?.groupValues?.getOrNull(1)?.let(::decodeAndroidXmlEntities)
                        }
                    }
                }
            }
        }
        if (quoted.isEmpty()) {
            quoted = when {
                xmlLower.contains("<img ") || xmlLower.contains("<img>") -> "[图片]"
                xmlLower.contains("<videomsg") -> "[视频]"
                xmlLower.contains("<voicemsg") -> "[语音]"
                xmlLower.contains("<emoji") -> "[表情]"
                xmlLower.contains("<location") -> "[位置]"
                else -> "[引用消息]"
            }
        }
        return AndroidParsedSpecialText(
            displayText = reply,
            quotedText = replaceWeChatEmojis(quoted),
            replyText = reply,
            refServerId = refServerId,
            refCreateTime = refCreateTime,
            refLocalType = refLocalType,
            refTimestampHint = refTimestampHint,
            refContentHint = refContentHint
        )
    }
    val hasUrl = lower.contains("http://") || lower.contains("https://")
    val hasXmlPay = lower.contains("<wcpayinfo") || lower.contains("<paysubtype>") || lower.contains("<pay_subtype>")
    val isWeChatTransfer = hasXmlPay || (
        trimmed.contains("转账") && (
            trimmed.contains("微信转账") ||
                trimmed.contains("收到转账") ||
                trimmed.contains("发出转账") ||
                trimmed.contains("如需收钱") ||
                trimmed.contains("升级至最新版本")
            )
        )
    if (isWeChatTransfer) {
        val subtypeRaw = Regex("<pay_?subtype>(.*?)</pay_?subtype>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
            .find(trimmed)?.groupValues?.getOrNull(1)
            ?.replace("<![CDATA[", "")?.replace("]]>", "")?.trim()
        val direction = when (subtypeRaw) {
            "1" -> "sent"
            "3" -> "received"
            "4" -> "returned"
            else -> "unknown"
        }
        val feeDescRaw = Regex("<feedesc>(.*?)</feedesc>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
            .find(trimmed)?.groupValues?.getOrNull(1)
            ?.replace("<![CDATA[", "")?.replace("]]>", "")?.trim()
        val amount = feeDescRaw?.let { Regex("(\\d+(?:\\.\\d{1,2})?)").find(it)?.groupValues?.getOrNull(1) }
            ?: Regex("[￥¥]?\\s*(\\d+(?:\\.\\d{1,2})?)\\s*元").find(trimmed)?.groupValues?.getOrNull(1)
            ?: Regex("[￥¥]\\s*(\\d+(?:\\.\\d{1,2})?)").find(trimmed)?.groupValues?.getOrNull(1)
        val actionText = when (direction) {
            "received" -> "收到转账"
            "sent" -> "发出转账"
            "returned" -> "转账已退回"
            else -> "收到或发出转账"
        }
        val subtitle = if (!amount.isNullOrEmpty()) "${actionText}￥${amount}元。" else "${actionText}。"
        return AndroidParsedSpecialText(
            displayText = "转账\n$subtitle",
            title = "转账",
            isTransfer = true,
            transferDirection = direction,
            transferSubtitle = subtitle
        )
    }

    val isWeChatRedPacket = localType == 8594229559345L ||
        trimmed.contains("微信红包") ||
        trimmed.contains("收到红包") ||
        trimmed.contains("发出红包")
    if (isWeChatRedPacket) {
        val cleanedLines = trimmed.replace(Regex("https?://\\S+"), "")
            .lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .filterNot { it == "微信红包" || it == "[微信红包]" || it == "[红包]" }
        val subtitle = replaceWeChatEmojis(cleanedLines.joinToString(" ").ifEmpty { "恭喜发财，大吉大利" })
        return AndroidParsedSpecialText(
            displayText = "红包\n$subtitle",
            title = "红包",
            isRedPacket = true,
            redPacketSubtitle = subtitle
        )
    }

    val isTransferOrRedPacket =
        trimmed.contains("微信转账") ||
            trimmed.contains("收到转账") ||
            (trimmed.contains("转账") && (trimmed.contains("如需收钱") || trimmed.contains("升级至最新版本"))) ||
            lower.contains("support.weixin.qq.com/cgi-bin/mmsupport-bin/readtemplate")

    if (isTransferOrRedPacket && hasUrl) {
        val cleaned = trimmed.replace(Regex("https?://\\S+"), "")
            .lines()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .joinToString("\n")
        return AndroidParsedSpecialText(displayText = replaceWeChatEmojis(cleaned.ifEmpty { trimmed }))
    }

    if (hasUrl && !trimmed.contains("<")) {
        val urlRegex = Regex("https?://[^\\s]+")
        val match = urlRegex.findAll(trimmed).lastOrNull()
        if (match != null) {
            val urlStr = match.value
            val withoutUrl = trimmed.removeRange(match.range)
            val lines = withoutUrl.lines().map { it.trim() }.filter { it.isNotEmpty() }
            if (lines.isNotEmpty()) {
                val host = try {
                    Uri.parse(urlStr).host ?: urlStr
                } catch (_: Exception) {
                    urlStr
                }
                val lowerHost = host.lowercase()
                val rawDetails = if (lines.size > 1) lines.drop(1).joinToString("\n") else ""
                val isCompactShopCard = (lowerHost.contains("dianping.com") || lowerHost.contains("meituan.com"))
                    && rawDetails.length <= 80
                    && !rawDetails.contains("#")
                return AndroidParsedSpecialText(
                    displayText = replaceWeChatEmojis(trimmed),
                    title = replaceWeChatEmojis(lines.first()),
                    details = if (isCompactShopCard) replaceWeChatEmojis(rawDetails) else "",
                    linkUrl = urlStr,
                    hostLabel = host
                )
            }
        }
    }
    return AndroidParsedSpecialText(displayText = replaceWeChatEmojis(trimmed))
}


private val weChatEmojiTable: Map<String, String> = mapOf(
    "微笑" to "🙂", "撇嘴" to "😟", "色" to "😍", "发呆" to "😦", "得意" to "😎",
    "流泪" to "😭", "害羞" to "😊", "闭嘴" to "🤐", "睡" to "😪", "大哭" to "😢",
    "尴尬" to "😅", "发怒" to "😡", "调皮" to "😛", "呲牙" to "😁", "惊讶" to "😲",
    "难过" to "🙁", "酷" to "😎", "冷汗" to "😰", "抓狂" to "😫", "吐" to "🤮",
    "偷笑" to "🤭", "可爱" to "😊", "白眼" to "🙄", "翻白眼" to "🙄", "傲慢" to "😕",
    "饥饿" to "😋", "困" to "😪", "惊恐" to "😨", "流汗" to "😓", "憨笑" to "😀",
    "悠闲" to "🚬", "奋斗" to "💪", "咒骂" to "🤬", "疑问" to "❓", "嘘" to "🤫",
    "晕" to "😵", "折磨" to "😣", "衰" to "😢", "骷髅" to "💀", "敲打" to "🤕",
    "再见" to "👋", "擦汗" to "😅", "抠鼻" to "🤭", "鼓掌" to "👏", "糗大了" to "😑",
    "坏笑" to "😬", "左哼哼" to "😤", "右哼哼" to "😤", "哈欠" to "🥱", "鄙视" to "😒",
    "委屈" to "🙁", "快哭了" to "😥", "阴险" to "😏", "亲亲" to "😚", "吓" to "😱",
    "可怜" to "🥺", "菜刀" to "🔪", "西瓜" to "🍉", "啤酒" to "🍺", "篮球" to "🏀",
    "乒乓" to "🏓", "咖啡" to "☕", "饭" to "🍚", "猪头" to "🐷", "玫瑰" to "🌹",
    "凋谢" to "🥀", "示爱" to "👄", "嘴唇" to "👄", "爱心" to "❤️", "心碎" to "💔",
    "蛋糕" to "🎂", "闪电" to "⚡", "炸弹" to "💣", "刀" to "⚔️", "足球" to "⚽",
    "瓢虫" to "🐞", "便便" to "💩", "月亮" to "🌙", "太阳" to "🌞", "礼物" to "🎁",
    "拥抱" to "🤗", "强" to "👍", "赞" to "👍", "弱" to "👎", "踩" to "👎",
    "握手" to "🤝", "胜利" to "✌️", "抱拳" to "🙏", "勾引" to "😏", "拳头" to "✊",
    "差劲" to "👎", "爱你" to "🤟", "no" to "🙅", "ok" to "👌", "爱情" to "💑",
    "飞吻" to "😘", "跳跳" to "💃", "发抖" to "🥶", "怄火" to "😠", "转圈" to "💫",
    "磕头" to "🙇", "回头" to "👀", "跳绳" to "🤸", "挥手" to "👋", "激动" to "😆",
    "街舞" to "💃", "献吻" to "😗", "左太极" to "☯️", "右太极" to "☯️",
    "笑脸" to "😄", "开心" to "😄", "生病" to "😷", "破涕为笑" to "😂", "吐舌" to "😝",
    "脸红" to "😳", "恐惧" to "😱", "失望" to "😔", "无语" to "😒", "嘿哈" to "🤪",
    "捂脸" to "🤦", "奸笑" to "😏", "机智" to "🤓", "皱眉" to "🥺", "耶" to "✌️",
    "吃瓜" to "🍉", "加油" to "💪", "加油加油" to "💪", "汗" to "😓", "天啊" to "😲",
    "emm" to "😑", "社会社会" to "😎", "旺柴" to "🐶", "好的" to "👌", "打脸" to "🤕",
    "哇" to "🤩", "裂开" to "🤯", "苦涩" to "😣", "叹气" to "😮‍💨", "让我看看" to "👀",
    "666" to "6️⃣6️⃣6️⃣", "红包" to "🧧", "發" to "🀅", "发" to "🀅", "福" to "福",
    "烟花" to "🎆", "爆竹" to "🧨", "庆祝" to "🎉", "合十" to "🙏", "强壮" to "💪",
    "鬼魂" to "👻", "鸡" to "🐥", "企鹅" to "🐧", "小狗" to "🐶"
)

private val weChatEmojiRegex = Regex("\\[([^\\[\\]]{1,8})\\]")

private fun replaceWeChatEmojis(input: String): String {
    if (!input.contains("[")) return input
    return weChatEmojiRegex.replace(input) { m ->
        val key = m.groupValues[1]
        weChatEmojiTable[key] ?: weChatEmojiTable[key.lowercase()] ?: m.value
    }
}


private data class AndroidFileAttachment(
    val fileName: String,
    val sizeText: String,
    val fileExtension: String,
    val file: File?
) {
    val extLabel: String get() = if (fileExtension.isEmpty()) "FILE" else fileExtension.uppercase()
    val badgeColor: Color
        get() = when (fileExtension.lowercase()) {
            "pdf" -> Color(0xFFE53E35)
            "zip", "rar", "7z", "tar", "gz", "bz2" -> Color(0xFF8E5CE0)
            "doc", "docx", "pages", "rtf", "txt", "md" -> Color(0xFF337AEB)
            "xls", "xlsx", "csv", "numbers" -> Color(0xFF21A15C)
            "ppt", "pptx", "key" -> Color(0xFFF07524)
            "mp3", "m4a", "wav", "flac", "aac", "mp4", "mov", "mkv", "avi", "webm" -> Color(0xFF5757DB)
            else -> Color(0xFF7A808A)
        }
}

private val androidFileSizeLineRegex = Regex("^(\\d+(?:\\.\\d+)?)\\s*(B|K|KB|M|MB|G|GB)$", RegexOption.IGNORE_CASE)
private val androidExcludedFileExts = setOf("wxgf", "jpg", "jpeg", "png", "gif", "webp", "heic", "silk", "amr")

private fun parseAndroidFileAttachment(message: ChatMessage, mediaFile: File?): AndroidFileAttachment? {
    val content = message.content.trim()
    if (content.startsWith("[聊天记录]") || (content.startsWith("<?xml") && content.contains("<type>19</type>"))) {
        return null
    }
    val kind = (message.mediaKind ?: "").lowercase()
    val isExplicitFileMedia = kind == "file" || message.localType == 25769803825L

    var parsedName = ""
    var parsedSize = ""

    if (content.contains("<appmsg") && content.contains("<type>6</type>")) {
        parsedName = extractAndroidXmlTag("title", content)
        parsedSize = extractAndroidXmlTag("des", content)
        if (parsedSize.isEmpty()) {
            val bytes = extractAndroidXmlTag("totallen", content).toLongOrNull()
            if (bytes != null && bytes > 0L) parsedSize = formatAndroidFileBytes(bytes)
        }
    } else if (isExplicitFileMedia) {
        val lines = content.lines().map { it.trim() }.filter { it.isNotEmpty() }
        if (lines.isNotEmpty() && !lines[0].startsWith("[")) {
            parsedName = lines[0]
            if (lines.size >= 2 && androidFileSizeLineRegex.matches(lines[1])) {
                parsedSize = lines[1]
            }
        }
    } else {
        val lines = content.lines().map { it.trim() }.filter { it.isNotEmpty() }
        if (lines.size == 2 &&
            !lines[0].contains("://") &&
            !lines[0].startsWith("[") &&
            lines[0].contains(".") &&
            androidFileSizeLineRegex.matches(lines[1])
        ) {
            val ext = lines[0].substringAfterLast('.', "").lowercase()
            if (ext.isNotEmpty() && ext.length <= 10 && ext !in androidExcludedFileExts) {
                parsedName = lines[0]
                parsedSize = lines[1]
            }
        }
    }

    if (parsedName.isEmpty() && isExplicitFileMedia && mediaFile != null) {
        val raw = mediaFile.name
        parsedName = if (raw.lowercase().endsWith(".enc")) raw.dropLast(4) else raw
    }

    if (parsedName.isEmpty()) return null

    if (parsedSize.isEmpty() && mediaFile != null && mediaFile.exists() && mediaFile.length() > 0L) {
        parsedSize = formatAndroidFileBytes(mediaFile.length())
    }

    var ext = parsedName.substringAfterLast('.', "").lowercase()
    if (ext.isEmpty() && mediaFile != null) {
        val clean = if (mediaFile.name.lowercase().endsWith(".enc")) mediaFile.name.dropLast(4) else mediaFile.name
        ext = clean.substringAfterLast('.', "").lowercase()
    }

    return AndroidFileAttachment(
        fileName = parsedName,
        sizeText = parsedSize,
        fileExtension = ext,
        file = mediaFile
    )
}

private fun extractAndroidXmlTag(tag: String, xml: String): String {
    val pattern = Regex("<\\s*${Regex.escape(tag)}\\s*>\\s*(?:<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>|([^<]*))\\s*<\\s*/\\s*${Regex.escape(tag)}\\s*>", RegexOption.IGNORE_CASE)
    val m = pattern.find(xml) ?: return ""
    return (m.groups[1]?.value ?: m.groups[2]?.value ?: "").trim()
}

private fun formatAndroidFileBytes(bytes: Long): String {
    val kb = bytes / 1024.0
    if (kb < 1024.0) return "${kb.toInt().coerceAtLeast(1)} KB"
    val mb = kb / 1024.0
    if (mb < 1024.0) return String.format(java.util.Locale.US, "%.1f MB", mb)
    return String.format(java.util.Locale.US, "%.2f GB", mb / 1024.0)
}

@Composable
private fun FileAttachmentBubble(
    info: AndroidFileAttachment,
    isFromMe: Boolean,
    outgoingIsLight: Boolean,
    bgColor: Color,
    textColor: Color,
    fontScale: Float,
    onClick: () -> Unit
) {
    val subColor = textColor.copy(alpha = 0.78f)
    val metaParts = listOf(info.extLabel, info.sizeText).filter { it.isNotEmpty() }
    val metaText = if (metaParts.isEmpty()) "文件" else metaParts.joinToString(" · ")
    Row(
        modifier = Modifier
            .widthIn(max = 264.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(bgColor)
            .then(
                if (isFromMe && outgoingIsLight)
                    Modifier.border(0.8.dp, Color.Black.copy(alpha = 0.14f), RoundedCornerShape(16.dp))
                else if (!isFromMe)
                    Modifier.border(0.8.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.2f), RoundedCornerShape(16.dp))
                else Modifier
            )
            .clickable(enabled = info.file != null) { onClick() }
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Box(
            modifier = Modifier
                .size(width = 44.dp, height = 48.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(info.badgeColor.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center
        ) {
            Text(
                text = info.extLabel.take(4),
                color = info.badgeColor,
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                text = info.fileName,
                color = textColor,
                fontSize = (14.5f * fontScale).sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = if (info.file != null) "$metaText · 点击打开" else "$metaText · 资源未导出",
                color = subColor,
                fontSize = (11.5f * fontScale).sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

private fun openAttachmentFile(
    context: android.content.Context,
    db: DatabaseManager,
    file: File,
    fileExtension: String
) {
    val playable = db.resolvePlayableFile(file)
    if (playable == null || !playable.exists()) {
        Toast.makeText(context, "未找到对应的附件文件", Toast.LENGTH_SHORT).show()
        return
    }
    try {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", playable)
        val cleanExt = fileExtension.lowercase().ifEmpty {
            val raw = playable.name
            if (raw.lowercase().endsWith(".enc")) raw.dropLast(4).substringAfterLast('.', "").lowercase()
            else raw.substringAfterLast('.', "").lowercase()
        }
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(cleanExt) ?: "*/*"
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(intent)
    } catch (_: ActivityNotFoundException) {
        try {
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", playable)
            val fallbackIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "*/*")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(fallbackIntent)
        } catch (_: Exception) {
            Toast.makeText(context, "未找到可打开此类型文件的应用", Toast.LENGTH_SHORT).show()
        }
    } catch (e: Exception) {
        Toast.makeText(context, "打开文件失败: ${e.message ?: "未知错误"}", Toast.LENGTH_SHORT).show()
    }
}


@Composable
private fun ArchiveIndexMergeCard(
    db: DatabaseManager,
    onAccountChanged: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var accounts by remember { mutableStateOf(db.accounts) }
    var targetAccountId by remember { mutableStateOf(db.activeAccountId) }
    var baseAccountId by remember { mutableStateOf(db.activeAccountId) }
    var patchAccountId by remember { mutableStateOf(db.accounts.firstOrNull { it.id != db.activeAccountId }?.id ?: "") }
    var customPath by remember { mutableStateOf("") }
    var showCustomIndexDialog by remember { mutableStateOf(false) }
    var showMergeDialog by remember { mutableStateOf(false) }
    var skipWxgf by remember { mutableStateOf(true) }
    var createBackup by remember { mutableStateOf(true) }
    var isBusy by remember { mutableStateOf(false) }
    var progressMsg by remember { mutableStateOf("") }
    var progressVal by remember { mutableStateOf(0f) }
    var statusText by remember { mutableStateOf<String?>(null) }
    var errorText by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(db.activeAccountId, db.accounts.size) {
        accounts = db.accounts
        targetAccountId = db.activeAccountId
        baseAccountId = db.activeAccountId
        if (patchAccountId.isEmpty() || patchAccountId == baseAccountId) {
            patchAccountId = db.accounts.firstOrNull { it.id != baseAccountId }?.id ?: ""
        }
    }

    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text("本地索引与增量合并", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                "支持直接在手机本地索引 SQLite（foxmemory.db）或批量 .sql 导出包，生成 foxmemory_indexed.db、foxmemory.db、resource-report.jsonl 与 sync_manifest.json。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Checkbox(checked = skipWxgf, onCheckedChange = { skipWxgf = it }, enabled = !isBusy)
                Text("跳过未转换的 .wxgf 原始文件", style = MaterialTheme.typography.bodySmall)
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                Button(
                    onClick = {
                        val dir = db.directoryFor(targetAccountId)
                        isBusy = true
                        statusText = null
                        errorText = null
                        progressVal = 0.02f
                        progressMsg = "正在扫描当前账号目录..."
                        scope.launch(Dispatchers.IO) {
                            try {
                                val res = ArchiveIndexer.indexArchive(dir, skipWxgf = skipWxgf) { msg, f ->
                                    scope.launch(Dispatchers.Main) {
                                        progressMsg = msg
                                        progressVal = f
                                    }
                                }
                                withContext(Dispatchers.Main) {
                                    isBusy = false
                                    val label = "SQLite"
                                    statusText = "索引完成（$label）：${res.sessions} 个会话，${res.messages} 条消息，${res.mediaRows} 条媒体索引（${res.sizeMB} MB）"
                                    db.openIfAvailable()
                                    onAccountChanged()
                                }
                            } catch (e: Exception) {
                                withContext(Dispatchers.Main) {
                                    isBusy = false
                                    errorText = e.message ?: "索引失败"
                                }
                            }
                        }
                    },
                    enabled = !isBusy,
                    modifier = Modifier.weight(1f)
                ) {
                    Text("索引当前账号")
                }

                OutlinedButton(
                    onClick = {
                        customPath = db.rootDir.absolutePath
                        showCustomIndexDialog = true
                    },
                    enabled = !isBusy,
                    modifier = Modifier.weight(1f)
                ) {
                    Text("指定目录索引")
                }
            }

            OutlinedButton(
                onClick = {
                    accounts = db.accounts
                    baseAccountId = db.activeAccountId
                    if (patchAccountId.isEmpty() || patchAccountId == baseAccountId) {
                        patchAccountId = accounts.firstOrNull { it.id != baseAccountId }?.id ?: ""
                    }
                    showMergeDialog = true
                },
                enabled = !isBusy,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("增量合并 SQLite 归档")
            }

            if (isBusy) {
                LinearProgressIndicator(progress = { progressVal }, modifier = Modifier.fillMaxWidth())
                Text(progressMsg, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                statusText?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = Color(0xFF1F8A4C))
                }
                errorText?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
            }
        }
    }

    if (showCustomIndexDialog) {
        AlertDialog(
            onDismissRequest = { showCustomIndexDialog = false },
            title = { Text("指定导出包目录并索引") },
            text = {
                OutlinedTextField(
                    value = customPath,
                    onValueChange = { customPath = it },
                    label = { Text("导出包文件夹绝对路径") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val dir = File(customPath.trim())
                    showCustomIndexDialog = false
                    isBusy = true
                    statusText = null
                    errorText = null
                    progressVal = 0.02f
                    progressMsg = "正在检查目录..."
                    scope.launch(Dispatchers.IO) {
                        try {
                            val res = ArchiveIndexer.indexArchive(dir, skipWxgf = skipWxgf) { msg, f ->
                                scope.launch(Dispatchers.Main) {
                                    progressMsg = msg
                                    progressVal = f
                                }
                            }
                            withContext(Dispatchers.Main) {
                                isBusy = false
                                statusText = "索引完成：${res.sessions} 个会话，${res.messages} 条消息，${res.mediaRows} 条媒体索引（${res.sizeMB} MB）"
                                db.openIfAvailable()
                                onAccountChanged()
                            }
                        } catch (e: Exception) {
                            withContext(Dispatchers.Main) {
                                isBusy = false
                                errorText = e.message ?: "索引失败"
                            }
                        }
                    }
                }) { Text("开始索引") }
            },
            dismissButton = {
                TextButton(onClick = { showCustomIndexDialog = false }) { Text("取消") }
            }
        )
    }

    if (showMergeDialog) {
        AlertDialog(
            onDismissRequest = { showMergeDialog = false },
            title = { Text("增量合并 SQLite 归档") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("将「增量账号」中的新消息与媒体去重合并进「主账号」：", style = MaterialTheme.typography.bodySmall)
                    if (accounts.size < 2) {
                        Text("请先在上方「本地账号管理」中新建并导入第二个账号作为增量源。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    } else {
                        Text("主归档：${accounts.firstOrNull { it.id == baseAccountId }?.name ?: baseAccountId}", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                        Text("选择增量归档账号：", style = MaterialTheme.typography.bodySmall)
                        accounts.filter { it.id != baseAccountId }.forEach { acc ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { patchAccountId = acc.id }
                                    .padding(vertical = 4.dp)
                            ) {
                                RadioButton(selected = patchAccountId == acc.id, onClick = { patchAccountId = acc.id })
                                Text(acc.name, style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(checked = createBackup, onCheckedChange = { createBackup = it })
                            Text("合并前自动备份原 foxmemory.db", style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = accounts.size >= 2 && patchAccountId.isNotEmpty() && patchAccountId != baseAccountId,
                    onClick = {
                        val baseDir = db.directoryFor(baseAccountId)
                        val patchDir = db.directoryFor(patchAccountId)
                        showMergeDialog = false
                        isBusy = true
                        statusText = null
                        errorText = null
                        progressVal = 0.02f
                        progressMsg = "正在初始化合并..."
                        scope.launch(Dispatchers.IO) {
                            try {
                                val res = ArchiveIndexer.mergeArchives(baseDir, patchDir, skipWxgf = skipWxgf, createBackup = createBackup) { msg, f ->
                                    scope.launch(Dispatchers.Main) {
                                        progressMsg = msg
                                        progressVal = f
                                    }
                                }
                                withContext(Dispatchers.Main) {
                                    isBusy = false
                                    statusText = "合并完成：新增 ${res.addedMessages} 条消息、${res.copiedMedia} 个媒体，跳过重复 ${res.skippedMessages} 条"
                                    db.openIfAvailable()
                                    onAccountChanged()
                                }
                            } catch (e: Exception) {
                                withContext(Dispatchers.Main) {
                                    isBusy = false
                                    errorText = e.message ?: "合并失败"
                                }
                            }
                        }
                    }
                ) { Text("开始合并") }
            },
            dismissButton = {
                TextButton(onClick = { showMergeDialog = false }) { Text("取消") }
            }
        )
    }
}

private object RemoteEmojiFetcher {
    data class EmojiInfo(val md5: String, val urls: List<String>)

    private const val MAX_BYTES = 8 * 1024 * 1024
    private const val TIMEOUT_MS = 8000
    private const val MOBILE_UA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.50"

    private val md5Regex = Regex("""md5\s*=\s*["']([0-9a-fA-F]{16,64})["']""", RegexOption.IGNORE_CASE)
    private val attrRegexes = listOf("cdnurl", "thumburl", "externurl").map { key ->
        Regex("""\b$key\s*=\s*["']([^"']+)["']""", RegexOption.IGNORE_CASE)
    }

    private fun cacheDir(context: android.content.Context): File {
        return File(context.cacheDir, "remote_emojis").apply { mkdirs() }
    }

    fun cachedFile(context: android.content.Context, xml: String): File? {
        val info = parseInfo(xml) ?: return null
        return getCachedFile(context, info.md5)
    }

    fun parseInfo(xml: String): EmojiInfo? {
        if (!xml.contains("<emoji") && !xml.contains("cdnurl") && !xml.contains("thumburl") && !xml.contains("externurl")) {
            return null
        }
        val md5 = md5Regex.find(xml)?.groupValues?.getOrNull(1)?.lowercase()
        val urls = linkedSetOf<String>()
        for (regex in attrRegexes) {
            val raw = regex.find(xml)?.groupValues?.getOrNull(1) ?: continue
            val unescaped = unescapeHtml(raw).trim()
            if (unescaped.startsWith("http://") || unescaped.startsWith("https://")) {
                urls.add(unescaped)
            }
        }
        if (urls.isEmpty()) return null
        val cacheKey = md5 ?: md5Hex(urls.first())
        return EmojiInfo(cacheKey, urls.toList())
    }

    fun getCachedFile(context: android.content.Context, md5: String): File? {
        val dir = cacheDir(context)
        for (ext in listOf("gif", "png", "webp", "jpg")) {
            val f = File(dir, "$md5.$ext")
            if (f.exists() && f.length() > 0L) return f
        }
        return null
    }

    fun fetchAndCache(context: android.content.Context, info: EmojiInfo): File? {
        getCachedFile(context, info.md5)?.let { return it }
        val dir = cacheDir(context)
        for (urlStr in info.urls) {
            var conn: java.net.HttpURLConnection? = null
            try {
                conn = (java.net.URL(urlStr).openConnection() as? java.net.HttpURLConnection) ?: continue
                conn.connectTimeout = TIMEOUT_MS
                conn.readTimeout = TIMEOUT_MS
                conn.instanceFollowRedirects = true
                conn.setRequestProperty("User-Agent", MOBILE_UA)
                conn.setRequestProperty("Accept", "image/*,*/*;q=0.8")
                if (conn.responseCode !in 200..299) continue
                val bytes = conn.inputStream.use { input ->
                    val out = java.io.ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val read = input.read(buf)
                        if (read == -1) break
                        total += read
                        if (total > MAX_BYTES) return@use null
                        out.write(buf, 0, read)
                    }
                    out.toByteArray()
                } ?: continue
                val ext = sniffImageExtension(bytes) ?: continue
                val tmp = File(dir, "${info.md5}.$ext.tmp")
                val dest = File(dir, "${info.md5}.$ext")
                tmp.writeBytes(bytes)
                if (!tmp.renameTo(dest)) {
                    dest.writeBytes(bytes)
                    tmp.delete()
                }
                return if (dest.exists() && dest.length() > 0L) dest else null
            } catch (_: Exception) {
                continue
            } finally {
                conn?.disconnect()
            }
        }
        return null
    }

    private fun sniffImageExtension(bytes: ByteArray): String? {
        if (bytes.size < 4) return null
        val b0 = bytes[0].toInt() and 0xFF
        val b1 = bytes[1].toInt() and 0xFF
        val b2 = bytes[2].toInt() and 0xFF
        val b3 = bytes[3].toInt() and 0xFF
        if (bytes.size >= 6 && b0 == 0x47 && b1 == 0x49 && b2 == 0x46 && b3 == 0x38) return "gif"
        if (bytes.size >= 8 && b0 == 0x89 && b1 == 0x50 && b2 == 0x4E && b3 == 0x47) return "png"
        if (b0 == 0xFF && b1 == 0xD8 && b2 == 0xFF) return "jpg"
        if (bytes.size >= 12 && b0 == 0x52 && b1 == 0x49 && b2 == 0x46 && b3 == 0x46) {
            val b8 = bytes[8].toInt() and 0xFF
            val b9 = bytes[9].toInt() and 0xFF
            val b10 = bytes[10].toInt() and 0xFF
            val b11 = bytes[11].toInt() and 0xFF
            if (b8 == 0x57 && b9 == 0x45 && b10 == 0x42 && b11 == 0x50) return "webp"
        }
        return null
    }

    private fun unescapeHtml(value: String): String {
        return value
            .replace("&amp;", "&")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
    }

    private fun md5Hex(text: String): String {
        val digest = java.security.MessageDigest.getInstance("MD5").digest(text.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }
}

private object PinnedSessionsStore {
    private const val PREFS_NAME = "foxmemory_prefs"
    private const val KEY_PINNED = "pinned_sessions"
    val pinnedState = mutableStateOf<Set<String>>(emptySet())
    private var initialized = false

    fun ensureLoaded(context: Context) {
        if (initialized) return
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        pinnedState.value = prefs.getStringSet(KEY_PINNED, emptySet())?.toSet() ?: emptySet()
        initialized = true
    }

    fun isPinned(context: Context, username: String): Boolean {
        ensureLoaded(context)
        return username in pinnedState.value
    }

    fun togglePin(context: Context, username: String) {
        ensureLoaded(context)
        val next = pinnedState.value.toMutableSet()
        if (!next.add(username)) {
            next.remove(username)
        }
        pinnedState.value = next
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putStringSet(KEY_PINNED, next)
            .apply()
    }
}

private data class FavoriteMessageSnapshot(
    val id: String,
    val localId: Long,
    val createTime: Long,
    val isFromMe: Boolean,
    val senderName: String,
    val kindName: String,
    val displayText: String,
    val serverId: Long = 0L,
    val localType: Long = 1L,
    val content: String = "",
    val mediaPath: String? = null,
    val mediaKind: String? = null
)

private data class FavoriteEntry(
    val id: String,
    val sessionUsername: String,
    val sessionTitle: String,
    val savedAt: Long,
    val messages: List<FavoriteMessageSnapshot>
)

private object FavoritesStore {
    private const val FILE_NAME = "favorites.json"
    val entriesState = mutableStateOf<List<FavoriteEntry>>(emptyList())
    private var initialized = false

    private fun storeFile(context: Context): File = File(context.filesDir, FILE_NAME)

    fun ensureLoaded(context: Context) {
        if (initialized) return
        initialized = true
        runCatching {
            val file = storeFile(context)
            if (!file.exists()) return
            val arr = org.json.JSONArray(file.readText(Charsets.UTF_8))
            val list = mutableListOf<FavoriteEntry>()
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val msgArr = obj.optJSONArray("messages") ?: org.json.JSONArray()
                val msgs = mutableListOf<FavoriteMessageSnapshot>()
                for (j in 0 until msgArr.length()) {
                    val m = msgArr.getJSONObject(j)
                    msgs.add(
                        FavoriteMessageSnapshot(
                            id = m.optString("id"),
                            localId = m.optLong("localId"),
                            createTime = m.optLong("createTime"),
                            isFromMe = m.optBoolean("isFromMe"),
                            senderName = m.optString("senderName"),
                            kindName = m.optString("kindName"),
                            displayText = m.optString("displayText"),
                            serverId = m.optLong("serverId", 0L),
                            localType = m.optLong("localType", 1L),
                            content = m.optString("content", ""),
                            mediaPath = m.optString("mediaPath").takeIf { it.isNotBlank() && it != "null" },
                            mediaKind = m.optString("mediaKind").takeIf { it.isNotBlank() && it != "null" }
                        )
                    )
                }
                list.add(
                    FavoriteEntry(
                        id = obj.optString("id"),
                        sessionUsername = obj.optString("sessionUsername"),
                        sessionTitle = obj.optString("sessionTitle"),
                        savedAt = obj.optLong("savedAt"),
                        messages = msgs
                    )
                )
            }
            entriesState.value = list
        }
    }

    private fun persist(context: Context, list: List<FavoriteEntry>) {
        runCatching {
            val arr = org.json.JSONArray()
            for (entry in list) {
                val msgArr = org.json.JSONArray()
                for (m in entry.messages) {
                    val msgObj = org.json.JSONObject()
                        .put("id", m.id)
                        .put("localId", m.localId)
                        .put("createTime", m.createTime)
                        .put("isFromMe", m.isFromMe)
                        .put("senderName", m.senderName)
                        .put("kindName", m.kindName)
                        .put("displayText", m.displayText)
                        .put("serverId", m.serverId)
                        .put("localType", m.localType)
                        .put("content", m.content)
                    if (m.mediaPath != null) msgObj.put("mediaPath", m.mediaPath)
                    if (m.mediaKind != null) msgObj.put("mediaKind", m.mediaKind)
                    msgArr.put(msgObj)
                }
                arr.put(
                    org.json.JSONObject()
                        .put("id", entry.id)
                        .put("sessionUsername", entry.sessionUsername)
                        .put("sessionTitle", entry.sessionTitle)
                        .put("savedAt", entry.savedAt)
                        .put("messages", msgArr)
                )
            }
            storeFile(context).writeText(arr.toString(), Charsets.UTF_8)
        }
    }

    fun addMessages(context: Context, session: ChatSession, messages: List<ChatMessage>) {
        ensureLoaded(context)
        if (messages.isEmpty()) return
        val ordered = messages.sortedBy { it.createTime }
        val snapshots = ordered.map { msg ->
            val preview = androidSearchPreviewText(msg.content, msg.localType)
                .ifBlank { msg.content.ifBlank { "[消息]" } }
            FavoriteMessageSnapshot(
                id = msg.id,
                localId = msg.localId,
                createTime = msg.createTime,
                isFromMe = msg.isFromMe,
                senderName = if (msg.isFromMe) "我" else session.title,
                kindName = msg.kind.name,
                displayText = preview,
                serverId = msg.serverId,
                localType = msg.localType,
                content = msg.content,
                mediaPath = msg.mediaPath,
                mediaKind = msg.mediaKind
            )
        }
        val entry = FavoriteEntry(
            id = java.util.UUID.randomUUID().toString(),
            sessionUsername = session.username,
            sessionTitle = session.title,
            savedAt = System.currentTimeMillis(),
            messages = snapshots
        )
        val next = listOf(entry) + entriesState.value
        entriesState.value = next
        persist(context, next)
    }

    fun removeEntry(context: Context, entryId: String) {
        ensureLoaded(context)
        val next = entriesState.value.filterNot { it.id == entryId }
        entriesState.value = next
        persist(context, next)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FavoritesDialog(
    db: DatabaseManager,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    LaunchedEffect(Unit) { FavoritesStore.ensureLoaded(context) }
    val entries = FavoritesStore.entriesState.value
    var selectedEntry by remember { mutableStateOf<FavoriteEntry?>(null) }

    if (selectedEntry != null) {
        FavoriteDetailDialog(
            db = db,
            entry = selectedEntry!!,
            onBack = { selectedEntry = null },
            onRemove = {
                FavoritesStore.removeEntry(context, selectedEntry!!.id)
                selectedEntry = null
            }
        )
        return
    }

    val fmt = remember { java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.getDefault()) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            modifier = Modifier.fillMaxSize(),
            topBar = {
                CenterAlignedTopAppBar(
                    navigationIcon = {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Filled.Close, contentDescription = "关闭")
                        }
                    },
                    title = { Text("收藏夹", fontWeight = FontWeight.SemiBold) }
                )
            }
        ) { padding ->
            if (entries.isEmpty()) {
                Box(
                    modifier = Modifier.fillMaxSize().padding(padding).padding(24.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(
                            Icons.Filled.Bookmark,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
                            modifier = Modifier.size(40.dp)
                        )
                        Text("暂无收藏内容", style = MaterialTheme.typography.titleMedium)
                        Text(
                            "在聊天详情页长按消息或多选消息即可添加到收藏夹",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxSize().padding(padding),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    items(entries, key = { it.id }) { entry ->
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            tonalElevation = 2.dp,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { selectedEntry = entry }
                        ) {
                            Row(
                                modifier = Modifier.padding(14.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(
                                        entry.sessionTitle,
                                        fontWeight = FontWeight.SemiBold,
                                        fontSize = 15.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    val first = entry.messages.firstOrNull()
                                    val firstText = when (first?.kindName) {
                                        "IMAGE" -> "[图片]"
                                        "VIDEO" -> "[视频]"
                                        "VOICE" -> "[语音消息]"
                                        "EMOJI" -> "[表情]"
                                        else -> first?.let {
                                            if (it.content.isNotBlank()) androidSearchPreviewText(it.content, it.localType) else it.displayText
                                        }.orEmpty()
                                    }
                                    if (firstText.isNotBlank()) {
                                        Text(
                                            firstText,
                                            fontSize = 13.sp,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                    Text(
                                        "${entry.messages.size} 条消息 · ${fmt.format(java.util.Date(entry.savedAt))}",
                                        fontSize = 11.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f)
                                    )
                                }
                                TextButton(onClick = { FavoritesStore.removeEntry(context, entry.id) }) {
                                    Text("取消收藏", color = Color(0xFFFF3B30), fontSize = 12.sp)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FavoriteDetailDialog(
    db: DatabaseManager,
    entry: FavoriteEntry,
    onBack: () -> Unit,
    onRemove: () -> Unit
) {
    val fmt = remember { java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.getDefault()) }
    var previewImageFile by remember { mutableStateOf<File?>(null) }
    var previewVideoFile by remember { mutableStateOf<File?>(null) }
    var activeVoicePlayer by remember { mutableStateOf<android.media.MediaPlayer?>(null) }

    DisposableEffect(Unit) {
        onDispose {
            runCatching {
                activeVoicePlayer?.stop()
                activeVoicePlayer?.release()
            }
            activeVoicePlayer = null
        }
    }

    Dialog(
        onDismissRequest = onBack,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            modifier = Modifier.fillMaxSize(),
            topBar = {
                CenterAlignedTopAppBar(
                    navigationIcon = {
                        IconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
                        }
                    },
                    title = { Text("收藏详情", fontWeight = FontWeight.SemiBold) },
                    actions = {
                        TextButton(onClick = onRemove) {
                            Text("取消收藏", color = Color(0xFFFF3B30))
                        }
                    }
                )
            }
        ) { padding ->
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item {
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 14.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text(
                            entry.sessionTitle,
                            fontSize = 20.sp,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Text(
                            "${entry.messages.size} 条收藏消息 · ${fmt.format(java.util.Date(entry.savedAt))}",
                            fontSize = 12.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
                items(entry.messages, key = { "${entry.id}_${it.id}" }) { snap ->
                    val chatMsg = ChatMessage(
                        localId = snap.localId,
                        serverId = snap.serverId,
                        createTime = snap.createTime,
                        sortSeq = 0L,
                        localType = snap.localType,
                        isFromMe = snap.isFromMe,
                        content = snap.content.ifBlank { snap.displayText },
                        mediaPath = snap.mediaPath,
                        mediaKind = snap.mediaKind
                    )
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = if (chatMsg.isFromMe) Alignment.End else Alignment.Start
                    ) {
                        if (chatMsg.createTime > 0L) {
                            Text(
                                fmt.format(java.util.Date(chatMsg.createTime * 1000L)),
                                fontSize = 10.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f),
                                textAlign = TextAlign.Center,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 6.dp, vertical = 2.dp)
                            )
                        }
                        MessageBubble(
                            db = db,
                            message = chatMsg,
                            fontScale = 1f,
                            outgoingBubbleColor = Color(0xFF007AFF),
                            mediaFile = db.resolveMediaFile(chatMsg.mediaPath),
                            onOpenImage = { file -> previewImageFile = file },
                            onOpenVideo = { file -> previewVideoFile = file },
                            onPlayVoice = { file ->
                                runCatching {
                                    activeVoicePlayer?.stop()
                                    activeVoicePlayer?.release()
                                }
                                activeVoicePlayer = runCatching {
                                    android.media.MediaPlayer().apply {
                                        setDataSource(file.absolutePath)
                                        prepare()
                                        start()
                                    }
                                }.getOrNull()
                            }
                        )
                    }
                }
            }
        }
    }

    if (previewImageFile != null) {
        AlertDialog(
            onDismissRequest = { previewImageFile = null },
            confirmButton = {
                TextButton(onClick = { previewImageFile = null }) { Text("关闭") }
            },
            text = {
                val bmp = remember(previewImageFile) {
                    android.graphics.BitmapFactory.decodeFile(previewImageFile!!.absolutePath)
                }
                if (bmp != null) {
                    androidx.compose.foundation.Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = "收藏图片",
                        modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp)
                    )
                } else {
                    Text("无法预览该图片文件")
                }
            }
        )
    }

    if (previewVideoFile != null) {
        val ctx = LocalContext.current
        LaunchedEffect(previewVideoFile) {
            val file = previewVideoFile ?: return@LaunchedEffect
            runCatching {
                val uri = androidx.core.content.FileProvider.getUriForFile(
                    ctx,
                    "${ctx.packageName}.fileprovider",
                    file
                )
                val intent = android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "video/*")
                    addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                ctx.startActivity(intent)
            }
            previewVideoFile = null
        }
    }
}

private data class OpenSourceLicenseItem(
    val name: String,
    val copyright: String,
    val license: String,
    val url: String,
    val usage: String,
    val notice: String
)

private val foxMemoryOpenSourceLicenses = listOf(
    OpenSourceLicenseItem(
        name = "llama.cpp",
        copyright = "Copyright (c) 2023-2024 The ggml authors",
        license = "MIT License",
        url = "https://github.com/ggml-org/llama.cpp",
        usage = "端侧离线 GGUF 模型推理构建脚本",
        notice = "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name = "whisper.cpp",
        copyright = "Copyright (c) 2023-2024 The ggml authors",
        license = "MIT License",
        url = "https://github.com/ggml-org/whisper.cpp",
        usage = "可选语音转文字模型（ggml-base-q5_1.bin）",
        notice = "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name = "ONNX Runtime",
        copyright = "Copyright (c) Microsoft Corporation",
        license = "MIT License",
        url = "https://github.com/microsoft/onnxruntime",
        usage = "可选 ONNX 语音识别模型推理标准",
        notice = "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name = "AndroidX / Jetpack Compose / Navigation / Emoji2",
        copyright = "Copyright (c) The Android Open Source Project",
        license = "Apache License 2.0",
        url = "https://developer.android.com/jetpack",
        usage = "Android 原生 UI 框架与组件库",
        notice = "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name = "Kotlin Coroutines",
        copyright = "Copyright (c) JetBrains s.r.o.",
        license = "Apache License 2.0",
        url = "https://github.com/Kotlin/kotlinx.coroutines",
        usage = "Android 异步与协程调度",
        notice = "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name = "Qwen3.5 / Qwen3-ASR",
        copyright = "Copyright (c) Alibaba Cloud (Qwen Team)",
        license = "Apache License 2.0",
        url = "https://huggingface.co/Qwen",
        usage = "可选下载的时间旅行与语音转文字预置模型",
        notice = "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name = "Gemma 4",
        copyright = "Copyright (c) Google LLC",
        license = "Apache License 2.0",
        url = "https://huggingface.co/google",
        usage = "可选下载的多模态预置模型（Gemma 4 E2B）",
        notice = "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name = "SenseVoiceSmall",
        copyright = "Copyright (c) FunASR / Alibaba Tongyi Lab",
        license = "FunASR Model License v1.1",
        url = "https://github.com/FunAudioLLM/SenseVoice",
        usage = "可选下载的中文语音转文字预置模型",
        notice = "遵循 FunASR Model License v1.1，商用需保留原作者署名与许可说明。"
    ),
    OpenSourceLicenseItem(
        name = "FFmpeg",
        copyright = "Copyright (c) FFmpeg developers",
        license = "LGPL v2.1+ / GPL v2+",
        url = "https://ffmpeg.org",
        usage = "桌面端 FoxMemory Studio 外部调用，用于 .wxgf 媒体转码",
        notice = "FoxMemory App 本身不内置 FFmpeg 二进制；仅在桌面端检测到系统已安装 ffmpeg 时按需外部调用。"
    ),
    OpenSourceLicenseItem(
        name = "SQLCipher",
        copyright = "Copyright (c) Zetetic LLC",
        license = "BSD-3-Clause License",
        url = "https://www.zetetic.net/sqlcipher/",
        usage = "桌面端 FoxMemory Studio 外部调用，用于本地数据库解密校验",
        notice = "Redistribution and use in source and binary forms, with or without modification, are permitted provided that the copyright notice and disclaimer are retained."
    )
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OpenSourceLicensesDialog(onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            modifier = Modifier.fillMaxSize(),
            topBar = {
                CenterAlignedTopAppBar(
                    navigationIcon = {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
                        }
                    },
                    title = { Text("开源许可与版权声明", fontWeight = FontWeight.SemiBold) }
                )
            }
        ) { padding ->
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item {
                    Text(
                        "FoxMemory 感谢以下开源项目与模型作者。以下保留了本应用及相关组件所使用的开源项目原作者版权声明与许可证摘要。用户自行通过链接添加的第三方模型由对应作者协议约束。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(bottom = 4.dp)
                    )
                }
                items(foxMemoryOpenSourceLicenses, key = { it.name }) { item ->
                    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(item.name, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp, modifier = Modifier.weight(1f))
                                Surface(
                                    shape = CircleShape,
                                    color = MaterialTheme.colorScheme.primary.copy(alpha = 0.14f)
                                ) {
                                    Text(
                                        item.license,
                                        fontSize = 10.5.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = MaterialTheme.colorScheme.primary,
                                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                                    )
                                }
                            }
                            Text(item.copyright, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurface)
                            Text(item.usage, fontSize = 11.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(item.notice, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(item.url, fontSize = 11.sp, color = MaterialTheme.colorScheme.primary)
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun UsageGuideDialog(onDismiss: () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Scaffold(
            modifier = Modifier.fillMaxSize(),
            topBar = {
                CenterAlignedTopAppBar(
                    navigationIcon = {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
                        }
                    },
                    title = { Text("使用引导", fontWeight = FontWeight.SemiBold) }
                )
            }
        ) { padding ->
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                item {
                    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Text("欢迎使用 FoxMemory", fontSize = 16.sp, fontWeight = FontWeight.Bold)
                            Text(
                                "FoxMemory 是一款纯免费、本地离线的聊天记录归档与查阅工具。所有聊天数据与媒体均保存在你的设备本地，不上传任何服务器。",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Text(
                                "电脑端下载：前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 页面下载 FoxMemory Studio（支持 macOS / Windows）。",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.primary
                            )
                        }
                    }
                }
                item {
                    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Text("快速开始（4 步完成）", fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text("1. 下载电脑端 FoxMemory Studio\n前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 页面下载适用于 macOS 或 Windows 的 FoxMemory Studio 客户端。", fontSize = 13.sp)
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("2. 导出聊天记录包\n打开 Studio，选择数据来源：\n• 电脑端直连导出（推荐，完整保留文件、红包、头像与表情）\n• iOS 未加密备份直读（支持联网补全头像/表情包与 .wxgf 转码）", fontSize = 13.sp)
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("3. 导入到手机 FoxMemory\n在「设置 → 聊天记录管理」开启 Wi-Fi 局域网无线接收（按提示输入 4 位 PIN），或将归档目录拷入本 App 数据目录。", fontSize = 13.sp)
                            HorizontalDivider(thickness = 0.5.dp, color = MaterialTheme.colorScheme.outlineVariant)
                            Text("4. 开始查阅与管理\n返回首页即可浏览聊天记录；如需隐私保护，可在设置中开启锁屏与本地加密。", fontSize = 13.sp)
                        }
                    }
                }
                item {
                    ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text("导入目录说明", fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                            Text(
                                "手动拷贝时，请将以下文件放入当前账号的数据目录：",
                                fontSize = 12.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Text(
                                "• foxmemory_indexed.db（或 .enc）\n• media/\n• media-extra/video/（可选）",
                                fontSize = 12.5.sp
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SponsorDeveloperDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val deepGreen = Color(0xFF146B40)
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val qrResId = remember(context) {
        context.resources.getIdentifier("sponsor_qr", "drawable", context.packageName)
    }
    val qrBitmap = remember(qrResId) {
        if (qrResId != 0) android.graphics.BitmapFactory.decodeResource(context.resources, qrResId) else null
    }

    fun saveQrToGallery(): Boolean {
        val bmp = qrBitmap ?: return false
        return try {
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, "FoxMemory_WeChat_Sponsor.jpg")
                put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, android.os.Environment.DIRECTORY_PICTURES + "/FoxMemory")
            }
            val uri = context.contentResolver.insert(
                android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                values
            ) ?: return false
            context.contentResolver.openOutputStream(uri)?.use { out ->
                bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 95, out)
            } ?: return false
            true
        } catch (_: Exception) {
            false
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Text("赞助开发者", fontWeight = FontWeight.Bold)
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(
                    "感谢使用FoxMemory，如果您喜欢，可以请开发者一杯咖啡。",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Medium
                )
                Text(
                    "开发者：小宗Makvo",
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                if (qrBitmap != null) {
                    Image(
                        bitmap = qrBitmap.asImageBitmap(),
                        contentDescription = "微信收款码",
                        modifier = Modifier
                            .size(220.dp)
                            .clip(RoundedCornerShape(12.dp)),
                        contentScale = ContentScale.Fit
                    )
                } else {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(12.dp),
                        color = MaterialTheme.colorScheme.surfaceVariant
                    ) {
                        Column(
                            modifier = Modifier.padding(20.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text("未找到收款码图片（sponsor_qr）", fontSize = 13.sp, fontWeight = FontWeight.Medium)
                            Text(
                                "请将微信收款码命名为 sponsor_qr.jpg 放入\nandroid/app/src/main/res/drawable/",
                                fontSize = 11.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }

                Text(
                    "可保存收款码到相册，再使用微信「扫一扫 → 相册」识别并输入任意金额支持开发者。",
                    fontSize = 11.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                Button(
                    onClick = {
                        val rawQr = "https://qr.alipay.com/fkx11451ejhrvfggtaqv55c"
                        val schemeUri = android.net.Uri.parse(
                            "alipays://platformapi/startapp?saId=10000007&qrcode=" +
                                android.net.Uri.encode(rawQr)
                        )
                        try {
                            context.startActivity(
                                android.content.Intent(android.content.Intent.ACTION_VIEW, schemeUri)
                            )
                            statusMessage = "已打开支付宝付款页面，感谢你的支持。"
                        } catch (_: Exception) {
                            try {
                                context.startActivity(
                                    android.content.Intent(
                                        android.content.Intent.ACTION_VIEW,
                                        android.net.Uri.parse(rawQr)
                                    )
                                )
                                statusMessage = "未检测到支付宝客户端，已在浏览器打开收款链接。"
                            } catch (_: Exception) {
                                statusMessage = "无法打开支付宝或浏览器，请稍后重试。"
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Color(0xFF1677FF),
                        contentColor = Color.White
                    )
                ) {
                    Text("跳转支付宝支持")
                }

                Button(
                    onClick = {
                        if (qrBitmap != null) saveQrToGallery()
                        val launchIntent = context.packageManager.getLaunchIntentForPackage("com.tencent.mm")
                        if (launchIntent != null) {
                            try {
                                context.startActivity(launchIntent)
                                statusMessage = "已打开微信，请在「扫一扫 → 相册」识别收款码。"
                            } catch (_: Exception) {
                                statusMessage = "打开微信失败，请先保存收款码后手动打开微信扫码。"
                            }
                        } else {
                            statusMessage = "未检测到微信，请先保存收款码后使用微信扫码。"
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = deepGreen, contentColor = Color.White)
                ) {
                    Text("跳转微信扫一扫")
                }

                OutlinedButton(
                    onClick = {
                        statusMessage = if (saveQrToGallery()) {
                            "已保存收款码至相册 Pictures/FoxMemory。"
                        } else {
                            "保存失败或未放入 sponsor_qr.jpg。"
                        }
                    },
                    enabled = qrBitmap != null,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("保存微信收款码到相册")
                }

                statusMessage?.let { msg ->
                    Text(msg, fontSize = 12.sp, color = deepGreen)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("关闭") }
        }
    )
}
