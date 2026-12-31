package diag.host;

import android.app.Activity;
import android.appwidget.*;
import android.content.*;
import android.os.Bundle;
import android.util.Log;
import android.widget.LinearLayout;

/** 診斷用桌面：把英文 App 小工具放進來（id 存起來，重開沿用＝模擬「更新後的舊小工具」；extra new=1 再加一個）。 */
public class Main extends Activity {
  @Override protected void onCreate(Bundle b) {
    super.onCreate(b);
    AppWidgetHost host = new AppWidgetHost(this, 77);
    host.startListening();
    AppWidgetManager mgr = AppWidgetManager.getInstance(this);
    SharedPreferences sp = getSharedPreferences("h", 0);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    ComponentName cn = new ComponentName("tw.bcc.englishapp.personal", "tw.bcc.english_learning_app.WordWidgetProvider");
    String ids = sp.getString("ids", "");
    if (ids.isEmpty() || getIntent().getBooleanExtra("new", false)) {
      int id = host.allocateAppWidgetId();
      boolean ok = mgr.bindAppWidgetIdIfAllowed(id, cn);
      Log.i("DIAGHOST", "bind " + id + " " + ok);
      ids = ids.isEmpty() ? ("" + id) : (ids + "," + id);
      sp.edit().putString("ids", ids).commit();
    }
    for (String s : ids.split(",")) {
      int id = Integer.parseInt(s);
      AppWidgetProviderInfo info = mgr.getAppWidgetInfo(id);
      Log.i("DIAGHOST", "widget " + id + " info=" + info);
      if (info == null) continue;
      AppWidgetHostView v = host.createView(getApplicationContext(), id, info);
      v.setAppWidget(id, info);
      root.addView(v, new LinearLayout.LayoutParams(1000, 500));
    }
    setContentView(root);
  }
}
