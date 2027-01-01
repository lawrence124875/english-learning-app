package tw.bcc.english_learning_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/**
 * 桌面小工具：單字＋翻譯＋例句，每 30 分鐘換一個（updatePeriodMillis）。
 * v38：「下一個」、喇叭發音、切換「全部／只顯示不熟悉」。
 * v39：「上一個」（記最近 20 個看過的字）、直接標 ★ 不熟悉、先藏翻譯點一下顯示、連續學習天數。
 * App 寫入的 key 見 lib/data/sources/word_widget_service.dart。
 * 小工具自己寫：ew_mode、ew_ofs、ew_cur（目前顯示的字）、ew_hist／ew_fwd／ew_pin／ew_pin_slot（上一個）、
 * ew_reveal（已顯示翻譯的字）、ew_msg（一次性提示）、ew_star_ops（按 ★ 的紀錄，App 讀取後寫回「不熟悉」）。
 * ★ 紀錄只由 App 寫入（starred_v1_*），小工具不直接改，避免覆蓋。
 */
class WordWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, mgr: AppWidgetManager, ids: IntArray) {
        WordWidget.renderAll(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, mgr: AppWidgetManager, id: Int, opts: android.os.Bundle) {
        WordWidget.renderAll(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val p = WordWidget.prefs(context)
        val action = intent.action
        if (action != null && action.startsWith("tw.bcc.englishapp.widget.") && action != WordWidget.ACTION_STAR) {
            p.edit().remove("ew_msg").commit()
        }
        when (action) {
            WordWidget.ACTION_NEXT -> {
                WordWidget.next(context, p)
                if (p.getString("ew_autospeak", "0") == "1") speakCurrent(context, p)
            }
            WordWidget.ACTION_PREV -> {
                WordWidget.prev(context, p)
                if (p.getString("ew_autospeak", "0") == "1") speakCurrent(context, p)
            }
            WordWidget.ACTION_MODE -> {
                // v40：全部 → 不熟悉 → 智慧複習 → 全部
                val next = when (p.getString("ew_mode", "all")) {
                    "all" -> "star"
                    "star" -> "review"
                    else -> "all"
                }
                p.edit().putString("ew_mode", next).putInt("ew_ofs", 0)
                    .remove("ew_pin").remove("ew_fwd").commit()
                WordWidget.renderAll(context)
            }
            WordWidget.ACTION_STAR -> WordWidget.toggleStar(context, p)
            WordWidget.ACTION_REVEAL -> {
                val cur = WordWidget.obj(p.getString("ew_cur", null))
                if (cur != null) p.edit().putString("ew_reveal", cur.optString("w")).commit()
                WordWidget.renderAll(context)
            }
            WordWidget.ACTION_SPEAK -> speakCurrent(context, p)
            else -> super.onReceive(context, intent)
        }
    }

    private fun speakCurrent(context: Context, p: SharedPreferences) {
        val cur = WordWidget.obj(p.getString("ew_cur", null)) ?: return
        val text = cur.optString("w")
        if (text.isEmpty()) return
        val rate = (p.getString("ew_rate", null)?.toFloatOrNull() ?: 0.4f) * 2f
        val pending = goAsync()
        WordSpeaker.speak(context.applicationContext, text, cur.optString("l", "en-US"), rate) {
            try {
                pending.finish()
            } catch (e: Exception) {
            }
        }
    }
}

object WordWidget {
    const val ACTION_NEXT = "tw.bcc.englishapp.widget.NEXT"
    const val ACTION_PREV = "tw.bcc.englishapp.widget.PREV"
    const val ACTION_MODE = "tw.bcc.englishapp.widget.MODE"
    const val ACTION_SPEAK = "tw.bcc.englishapp.widget.SPEAK"
    const val ACTION_STAR = "tw.bcc.englishapp.widget.STAR"
    const val ACTION_REVEAL = "tw.bcc.englishapp.widget.REVEAL"
    private const val SLOT_MS = 30L * 60L * 1000L
    private const val HIST_MAX = 20
    private const val STREAK_PH = "987654321"

    fun prefs(context: Context): SharedPreferences = HomeWidgetPlugin.getData(context)

    fun obj(s: String?): JSONObject? =
        try {
            if (s == null) null else JSONObject(s)
        } catch (e: Exception) {
            null
        }

    private fun list(p: SharedPreferences, key: String): JSONArray =
        try {
            JSONArray(p.getString(key, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }

    private fun same(a: JSONObject?, b: JSONObject?): Boolean =
        a != null && b != null && a.optString("w") == b.optString("w") &&
            a.optString("d") == b.optString("d") && a.optInt("i", -1) == b.optInt("i", -1)

    private fun slot(): Long = System.currentTimeMillis() / SLOT_MS

    // ---- ★（App 的「不熟悉」）----
    private fun key(o: JSONObject): String? =
        if (o.has("d") && o.has("i")) o.optString("d") + ":" + o.optInt("i") else null

    /** 小工具還沒被 App 套用的 ★ 紀錄（key → 加入／移出）。 */
    private fun pending(p: SharedPreferences): LinkedHashMap<String, Boolean> {
        val applied = p.getString("ew_star_applied", null)?.toLongOrNull() ?: 0L
        val ops = list(p, "ew_star_ops")
        val m = LinkedHashMap<String, Boolean>()
        for (k in 0 until ops.length()) {
            val o = ops.optJSONObject(k) ?: continue
            if (o.optLong("q") <= applied) continue
            m[o.optString("d") + ":" + o.optInt("i")] = o.optInt("a") == 1
        }
        return m
    }

    private fun baseSet(p: SharedPreferences): Set<String> {
        val ds = p.getString("ew_ds", "") ?: ""
        val arr = list(p, "ew_star_set")
        val s = HashSet<String>()
        for (k in 0 until arr.length()) s.add(ds + ":" + arr.optInt(k))
        return s
    }

    private fun starred(o: JSONObject, base: Set<String>, pend: Map<String, Boolean>): Boolean {
        val k = key(o) ?: return false
        return pend[k] ?: base.contains(k)
    }

    fun toggleStar(context: Context, p: SharedPreferences) {
        val cur = obj(p.getString("ew_cur", null))
        val k = cur?.let { key(it) }
        if (cur == null || k == null) {
            renderAll(context)
            return
        }
        val base = baseSet(p)
        val pend = pending(p)
        val add = !starred(cur, base, pend)
        if (add) {
            var net = 0
            for ((pk, v) in pend) {
                if (v && !base.contains(pk)) net++
                if (!v && base.contains(pk)) net--
            }
            val room = p.getString("ew_star_room", null)?.toLongOrNull() ?: Long.MAX_VALUE
            if (net + 1 > room) {
                p.edit().putString("ew_msg", p.getString("ew_star_full", "") ?: "").commit()
                renderAll(context)
                return
            }
        }
        val applied = p.getString("ew_star_applied", null)?.toLongOrNull() ?: 0L
        val old = list(p, "ew_star_ops")
        val ops = JSONArray()
        for (i in 0 until old.length()) {
            val o = old.optJSONObject(i) ?: continue
            if (o.optLong("q") > applied) ops.put(o)
        }
        val last = if (ops.length() > 0) ops.optJSONObject(ops.length() - 1).optLong("q") else 0L
        val q = maxOf(System.currentTimeMillis(), last + 1, applied + 1)
        ops.put(JSONObject().put("d", cur.optString("d")).put("i", cur.optInt("i")).put("a", if (add) 1 else 0).put("q", q))
        p.edit().putString("ew_star_ops", ops.toString()).remove("ew_msg").commit()
        renderAll(context)
    }

    // ---- 目前的字、上一個／下一個 ----
    private fun words(p: SharedPreferences): Pair<List<JSONObject>, Boolean> {
        val mode = p.getString("ew_mode", "all")
        val starMode = mode == "star"
        val all = list(p, "ew_all")
        if (mode == "review") {
            val rv = list(p, "ew_review")
            return if (rv.length() == 0) Pair((0 until all.length()).mapNotNull { all.optJSONObject(it) }, true)
            else Pair((0 until rv.length()).mapNotNull { rv.optJSONObject(it) }, false)
        }
        if (!starMode) return Pair((0 until all.length()).mapNotNull { all.optJSONObject(it) }, false)
        val base = baseSet(p)
        val pend = pending(p)
        val seen = HashSet<String>()
        val out = ArrayList<JSONObject>()
        for (arr in listOf(list(p, "ew_star"), all)) {
            for (k in 0 until arr.length()) {
                val o = arr.optJSONObject(k) ?: continue
                val id = key(o) ?: o.optString("w")
                if (seen.add(id) && starred(o, base, pend)) out.add(o)
            }
        }
        return if (out.isEmpty()) Pair((0 until all.length()).mapNotNull { all.optJSONObject(it) }, true)
        else Pair(out, false)
    }

    private fun live(p: SharedPreferences): JSONObject? {
        val arr = words(p).first
        if (arr.isEmpty()) return null
        val n = arr.size
        val idx = (((slot() + p.getInt("ew_ofs", 0)) % n) + n) % n
        return arr[idx.toInt()]
    }

    private fun push(p: SharedPreferences, e: SharedPreferences.Editor, key: String, o: JSONObject) {
        val arr = list(p, key)
        if (arr.length() > 0 && same(arr.optJSONObject(arr.length() - 1), o)) return
        val out = JSONArray()
        val start = maxOf(0, arr.length() - (HIST_MAX - 1))
        for (k in start until arr.length()) out.put(arr.opt(k))
        out.put(o)
        e.putString(key, out.toString())
    }

    private fun pop(p: SharedPreferences, e: SharedPreferences.Editor, key: String): JSONObject? {
        val arr = list(p, key)
        if (arr.length() == 0) return null
        val o = arr.optJSONObject(arr.length() - 1)
        val out = JSONArray()
        for (k in 0 until arr.length() - 1) out.put(arr.opt(k))
        e.putString(key, out.toString())
        return o
    }

    /** 決定目前顯示的字；自動換字時把剛才的字記進「上一個」。 */
    private fun current(p: SharedPreferences): JSONObject? {
        val e = p.edit()
        var pin = obj(p.getString("ew_pin", null))
        if (pin != null && p.getLong("ew_pin_slot", -1L) != slot()) {
            // 停在舊字超過一個時段：回到正常輪播。
            e.remove("ew_pin").remove("ew_fwd")
            pin = null
        }
        val prevCur = obj(p.getString("ew_cur", null))
        val now = pin ?: live(p)
        if (now == null) {
            e.remove("ew_cur").commit()
            return null
        }
        if (pin == null && prevCur != null && !same(prevCur, now)) {
            e.commit()
            val e2 = p.edit()
            push(p, e2, "ew_hist", prevCur)
            e2.putString("ew_cur", now.toString()).commit()
            return now
        }
        e.putString("ew_cur", now.toString()).commit()
        return now
    }

    fun next(context: Context, p: SharedPreferences) {
        current(p)
        val e = p.edit()
        val f = pop(p, e, "ew_fwd")
        if (f != null) {
            obj(p.getString("ew_cur", null))?.let { push(p, e, "ew_hist", it) }
            e.putString("ew_pin", f.toString()).putLong("ew_pin_slot", slot()).putString("ew_cur", f.toString())
        } else {
            e.remove("ew_pin").putInt("ew_ofs", p.getInt("ew_ofs", 0) + 1)
        }
        e.commit()
        renderAll(context)
    }

    fun prev(context: Context, p: SharedPreferences) {
        val cur = current(p)
        val e = p.edit()
        val h = pop(p, e, "ew_hist")
        if (h != null) {
            if (cur != null) push(p, e, "ew_fwd", cur)
            e.putString("ew_pin", h.toString()).putLong("ew_pin_slot", slot()).putString("ew_cur", h.toString())
        }
        e.commit()
        renderAll(context)
    }

    /** 回傳這次重畫了幾個小工具（App 端頻道用來確認）。 */
    fun renderAll(context: Context): Int {
        val mgr = AppWidgetManager.getInstance(context)
        val ids = mgr.getAppWidgetIds(ComponentName(context, WordWidgetProvider::class.java))
        if (ids.isEmpty()) return 0
        val p = prefs(context)
        p.edit().putString("ew_rt", java.text.SimpleDateFormat("HH:mm:ss", Locale.US).format(java.util.Date()))
            .putInt("ew_rn", ids.size).commit()
        val cur = try {
            current(p)
        } catch (e: Exception) {
            p.edit().putString("ew_kerr", e.toString().take(160)).commit()
            null
        }
        for (id in ids) {
            try {
                render(context, mgr, id, p, cur)
            } catch (e: Throwable) {
                // 顯示錯誤原因，不要一直停在「打開 App 開始」。
                try {
                    val v = RemoteViews(context.packageName, R.layout.ew_word_widget)
                    v.setTextViewText(R.id.ew_hint, "E: " + e.toString().take(160))
                    v.setViewVisibility(R.id.ew_hint, View.VISIBLE)
                    mgr.updateAppWidget(id, v)
                } catch (e2: Exception) {
                }
            }
        }
        return ids.size
    }

    private fun broadcast(context: Context, action: String, code: Int): PendingIntent {
        val i = Intent(context, WordWidgetProvider::class.java).setAction(action)
        return PendingIntent.getBroadcast(
            context, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun streakText(p: SharedPreferences): String {
        val n = p.getString("ew_streak", null)?.toIntOrNull() ?: 0
        val last = p.getString("ew_streak_last", "") ?: ""
        val tpl = p.getString("ew_streak_txt", "") ?: ""
        if (n < 1 || tpl.isEmpty()) return ""
        val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val cal = java.util.Calendar.getInstance()
        val today = fmt.format(cal.time)
        cal.add(java.util.Calendar.DAY_OF_YEAR, -1)
        val yesterday = fmt.format(cal.time)
        if (last != today && last != yesterday) return ""
        return "\uD83D\uDD25 " + tpl.replace(STREAK_PH, n.toString())
    }

    private fun render(context: Context, mgr: AppWidgetManager, id: Int, p: SharedPreferences, cur: JSONObject?) {
        val mode = p.getString("ew_mode", "all")
        val starMode = mode == "star"
        val reviewMode = mode == "review"
        val views = RemoteViews(context.packageName, R.layout.ew_word_widget)

        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
        if (launch != null) {
            views.setOnClickPendingIntent(
                R.id.ew_root,
                PendingIntent.getActivity(
                    context, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        }
        views.setOnClickPendingIntent(R.id.ew_next, broadcast(context, ACTION_NEXT, 1))
        views.setOnClickPendingIntent(R.id.ew_mode, broadcast(context, ACTION_MODE, 2))
        views.setOnClickPendingIntent(R.id.ew_speak, broadcast(context, ACTION_SPEAK, 3))
        views.setOnClickPendingIntent(R.id.ew_prev, broadcast(context, ACTION_PREV, 4))
        views.setOnClickPendingIntent(R.id.ew_star_word, broadcast(context, ACTION_STAR, 5))
        views.setImageViewResource(
            R.id.ew_mode,
            when {
                starMode -> R.drawable.ew_ic_filter_on
                reviewMode -> R.drawable.ew_ic_review
                else -> R.drawable.ew_ic_filter
            },
        )

        // 窄的尺寸只留「下一個」。
        val minW = try {
            mgr.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0)
        } catch (e: Exception) {
            0
        }
        val hasHist = list(p, "ew_hist").length() > 0
        views.setViewVisibility(R.id.ew_prev, if (minW in 1..219 || !hasHist) View.GONE else View.VISIBLE)

        if (cur == null) {
            views.setTextViewText(R.id.ew_word, context.getString(R.string.ew_widget_open))
            views.setTextViewText(R.id.ew_meaning, "")
            views.setViewVisibility(R.id.ew_star_word, View.GONE)
            setOptional(views, R.id.ew_example, "")
            setOptional(views, R.id.ew_trans, "")
            // 沒有單字時顯示 App 或小工具端的錯誤（有的話），方便回報原因。
            val err = listOf(p.getString("ew_err", "") ?: "", p.getString("ew_kerr", "") ?: "")
                .filter { it.isNotEmpty() }.joinToString(" / ")
            // 私人診斷版：顯示這個小工具屬於哪個 App、App 寫入與刷新狀態、這次繪製時間。
            val diag = "診斷 " + context.packageName.substringAfterLast('.') +
                " 字" + list(p, "ew_all").length() +
                " 寫" + (p.getString("ew_t0", "-") ?: "-") + "→" + (p.getString("ew_t", "-") ?: "-") +
                " 刷新" + (p.getString("ew_upd", "-") ?: "-") +
                " 繪" + (p.getString("ew_rt", "-") ?: "-") + " 個" + p.getInt("ew_rn", 0)
            setOptional(views, R.id.ew_hint, (if (err.isEmpty()) "" else "E: $err\n") + diag)
            mgr.updateAppWidget(id, views)
            return
        }
        if (p.contains("ew_kerr")) p.edit().remove("ew_kerr").apply()
        val w = cur.optString("w")
        views.setTextViewText(R.id.ew_word, w)
        val canStar = key(cur) != null
        views.setViewVisibility(R.id.ew_star_word, if (canStar) View.VISIBLE else View.GONE)
        if (canStar) {
            val on = starred(cur, baseSet(p), pending(p))
            views.setImageViewResource(R.id.ew_star_word, if (on) R.drawable.ew_ic_star else R.drawable.ew_ic_star_border)
        }

        val hide = p.getString("ew_hide", "0") == "1" && p.getString("ew_reveal", "") != w
        if (hide) {
            views.setTextViewText(R.id.ew_meaning, p.getString("ew_reveal_txt", "") ?: "")
            views.setTextColor(R.id.ew_meaning, context.getColor(R.color.ew_muted))
            views.setOnClickPendingIntent(R.id.ew_meaning, broadcast(context, ACTION_REVEAL, 6))
            setOptional(views, R.id.ew_trans, "")
        } else {
            views.setTextViewText(R.id.ew_meaning, cur.optString("m"))
            views.setTextColor(R.id.ew_meaning, context.getColor(R.color.ew_accent))
            setOptional(views, R.id.ew_trans, cur.optString("t"))
        }
        setOptional(views, R.id.ew_example, cur.optString("e"))

        val msg = p.getString("ew_msg", "") ?: ""
        val (shown, fallback) = words(p)
        val noStar = starMode && fallback
        val hint = when {
            msg.isNotEmpty() -> msg
            noStar -> p.getString("ew_hint", "") ?: ""
            reviewMode && fallback -> p.getString("ew_review_none", "") ?: ""
            reviewMode -> (p.getString("ew_review_lbl", "") ?: "") + " · " + shown.size
            else -> streakText(p)
        }
        setOptional(views, R.id.ew_hint, hint)
        mgr.updateAppWidget(id, views)
    }

    private fun setOptional(views: RemoteViews, viewId: Int, text: String) {
        views.setTextViewText(viewId, text)
        views.setViewVisibility(viewId, if (text.isEmpty()) View.GONE else View.VISIBLE)
    }
}

/** 用系統 TTS 念一個字；念完或 9 秒後一定呼叫 done（BroadcastReceiver.goAsync 上限 10 秒）。 */
object WordSpeaker {
    private var tts: TextToSpeech? = null

    fun speak(context: Context, text: String, lang: String, rate: Float, done: () -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var finished = false
        lateinit var engine: TextToSpeech
        val finish = Runnable {
            if (!finished) {
                finished = true
                try {
                    engine.shutdown()
                } catch (e: Exception) {
                }
                if (tts === engine) tts = null
                done()
            }
        }
        try {
            tts?.stop()
        } catch (e: Exception) {
        }
        engine = TextToSpeech(context) { status ->
            if (status != TextToSpeech.SUCCESS) {
                main.post(finish)
                return@TextToSpeech
            }
            try {
                engine.language = Locale.forLanguageTag(lang)
                engine.setSpeechRate(rate)
                engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) {
                        main.post(finish)
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        main.post(finish)
                    }
                })
                engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "ew_word")
            } catch (e: Exception) {
                main.post(finish)
            }
        }
        tts = engine
        main.postDelayed(finish, 9000)
    }
}
