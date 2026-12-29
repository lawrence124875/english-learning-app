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
 * v38 桌面小工具：單字＋翻譯＋例句，每 30 分鐘換一個（updatePeriodMillis），
 * 「下一個」、喇叭發音、★ 切換「全部／只顯示不熟悉」。
 * 資料由 App 寫入（lib/data/sources/word_widget_service.dart）：ew_all、ew_star、ew_rate、ew_hint、ew_autospeak。
 * 小工具自己寫：ew_mode（all／star）、ew_ofs（按「下一個」的累計）、ew_cur（目前顯示的字，給發音用）。
 */
class WordWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, mgr: AppWidgetManager, ids: IntArray) {
        for (id in ids) WordWidget.render(context, mgr, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val p = WordWidget.prefs(context)
        when (intent.action) {
            WordWidget.ACTION_NEXT -> {
                p.edit().putInt("ew_ofs", p.getInt("ew_ofs", 0) + 1).commit()
                WordWidget.renderAll(context)
                if (p.getString("ew_autospeak", "0") == "1") speakCurrent(context, p)
            }
            WordWidget.ACTION_MODE -> {
                val star = p.getString("ew_mode", "all") == "star"
                p.edit().putString("ew_mode", if (star) "all" else "star").putInt("ew_ofs", 0).commit()
                WordWidget.renderAll(context)
            }
            WordWidget.ACTION_SPEAK -> speakCurrent(context, p)
            else -> super.onReceive(context, intent)
        }
    }

    private fun speakCurrent(context: Context, p: SharedPreferences) {
        val cur = try {
            JSONObject(p.getString("ew_cur", null) ?: return)
        } catch (e: Exception) {
            return
        }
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
    const val ACTION_MODE = "tw.bcc.englishapp.widget.MODE"
    const val ACTION_SPEAK = "tw.bcc.englishapp.widget.SPEAK"
    private const val SLOT_MS = 30L * 60L * 1000L

    fun prefs(context: Context): SharedPreferences = HomeWidgetPlugin.getData(context)

    fun renderAll(context: Context) {
        val mgr = AppWidgetManager.getInstance(context)
        val ids = mgr.getAppWidgetIds(ComponentName(context, WordWidgetProvider::class.java))
        for (id in ids) render(context, mgr, id)
    }

    private fun list(p: SharedPreferences, key: String): JSONArray =
        try {
            JSONArray(p.getString(key, null) ?: "[]")
        } catch (e: Exception) {
            JSONArray()
        }

    private fun broadcast(context: Context, action: String, code: Int): PendingIntent {
        val i = Intent(context, WordWidgetProvider::class.java).setAction(action)
        return PendingIntent.getBroadcast(
            context, code, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    fun render(context: Context, mgr: AppWidgetManager, id: Int) {
        val p = prefs(context)
        val starMode = p.getString("ew_mode", "all") == "star"
        val star = list(p, "ew_star")
        val all = list(p, "ew_all")
        val useStar = starMode && star.length() > 0
        val arr = if (useStar) star else all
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
        views.setImageViewResource(R.id.ew_mode, if (starMode) R.drawable.ew_ic_star else R.drawable.ew_ic_star_border)

        if (arr.length() == 0) {
            views.setTextViewText(R.id.ew_word, context.getString(R.string.ew_widget_open))
            views.setTextViewText(R.id.ew_meaning, "")
            setOptional(views, R.id.ew_example, "")
            setOptional(views, R.id.ew_trans, "")
            setOptional(views, R.id.ew_hint, "")
            p.edit().remove("ew_cur").apply()
            mgr.updateAppWidget(id, views)
            return
        }
        val slot = System.currentTimeMillis() / SLOT_MS
        val n = arr.length()
        val idx = (((slot + p.getInt("ew_ofs", 0)) % n) + n) % n
        val o = arr.optJSONObject(idx.toInt()) ?: JSONObject()
        views.setTextViewText(R.id.ew_word, o.optString("w"))
        views.setTextViewText(R.id.ew_meaning, o.optString("m"))
        setOptional(views, R.id.ew_example, o.optString("e"))
        setOptional(views, R.id.ew_trans, o.optString("t"))
        setOptional(views, R.id.ew_hint, if (starMode && !useStar) p.getString("ew_hint", "") ?: "" else "")
        p.edit().putString("ew_cur", o.toString()).apply()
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
