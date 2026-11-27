package de.sonawane.transformation

import android.app.Activity
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

class StepsPrivacyActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val padding = (24 * resources.displayMetrics.density).toInt()
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(padding, padding, padding, padding)
            addView(TextView(context).apply {
                text = "Health Connect steps"
                textSize = 24f
            })
            addView(TextView(context).apply {
                text = "Transformation reads your daily step total to show it in Today and Walk. The total and its refresh time are saved in your private on-device diary. You can change step access in Health Connect."
                textSize = 16f
                setPadding(0, padding, 0, padding)
            })
            addView(Button(context).apply {
                text = "Done"
                setOnClickListener { finish() }
            })
        }
        setContentView(ScrollView(this).apply {
            fitsSystemWindows = true
            addView(content)
        })
    }
}
