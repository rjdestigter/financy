package io.github.rjdestigter.financy

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import io.github.rjdestigter.financy.ui.FinancyApp
import io.github.rjdestigter.financy.ui.FinancyTheme

class MainActivity : ComponentActivity() {
    private val model: HouseholdModel by viewModels()

    // Any type: a provider may not call a data file JSON. The engine refuses what isn't one, in plain words.
    private val pickFile = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        uri?.let { model.openFile(it) }
    }

    private val createCopy = registerForActivityResult(CreateCopy()) { uri -> uri?.let(model::saveCopy) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            FinancyTheme {
                FinancyApp(
                    model = model,
                    onOpenFile = { pickFile.launch(arrayOf("*/*")) },
                    onSaveCopy = { name, beside -> createCopy.launch(CreateCopy.Request(name, beside)) },
                )
            }
        }
    }
}

/** Asks where to save a copy, named, starting in the file's folder where the provider allows it. */
class CreateCopy : ActivityResultContract<CreateCopy.Request, Uri?>() {
    data class Request(val name: String, val beside: Uri?)

    override fun createIntent(context: Context, input: Request): Intent =
        Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/json")
            .putExtra(Intent.EXTRA_TITLE, input.name)
            .apply { input.beside?.let { putExtra(DocumentsContract.EXTRA_INITIAL_URI, it) } }

    override fun parseResult(resultCode: Int, intent: Intent?): Uri? =
        intent?.data.takeIf { resultCode == Activity.RESULT_OK }
}
