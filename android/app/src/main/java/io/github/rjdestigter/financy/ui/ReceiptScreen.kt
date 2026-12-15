package io.github.rjdestigter.financy.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.R
import java.time.LocalDate
import org.json.JSONArray
import org.json.JSONObject

/** One line of the receipt as typed: what was bought, as printed, and its amount. */
private data class ReceiptLineDraft(
    val text: String = "",
    val amount: String = "",
    val discount: Boolean = false,
    val categoryID: String? = null,
)

private data class ReceiptTaxDraft(val name: String, val amount: String = "")

private val linesSaver = listSaver<SnapshotStateList<ReceiptLineDraft>, String>(
    save = { lines -> lines.flatMap { listOf(it.text, it.amount, it.discount.toString(), it.categoryID.orEmpty()) } },
    restore = { saved ->
        saved.chunked(4).map { (text, amount, discount, category) ->
            ReceiptLineDraft(text, amount, discount.toBoolean(), category.ifEmpty { null })
        }.toMutableStateList()
    },
)

private val taxesSaver = listSaver<SnapshotStateList<ReceiptTaxDraft>, String>(
    save = { taxes -> taxes.flatMap { listOf(it.name, it.amount) } },
    restore = { saved -> saved.chunked(2).map { (name, amount) -> ReceiptTaxDraft(name, amount) }.toMutableStateList() },
)

/** The last four digits of a card, or nothing. */
private val lastFour = Regex("""\d{4}""")

/**
 * Add a receipt as printed: its lines, taxes and total, which must add up to the cent as the engine requires. It's
 * matched to the purchase it paid for and splits it into the lines, or waits for the statement with it.
 */
@Composable
fun ReceiptScreen(model: HouseholdModel, household: Household, notice: @Composable () -> Unit, onClose: () -> Unit,
                  onDone: (EntryDone?) -> Unit) {
    val context = LocalContext.current
    val sender = remember(household.session) { EntrySender(model, household) }
    val shown = rememberEntryContext(model, household)
    val taxName = stringResource(R.string.receipt_tax)

    var store by rememberSaveable { mutableStateOf("") }
    var date by rememberSaveable { mutableStateOf<String?>(null) }
    val lines = rememberSaveable(saver = linesSaver) { mutableListOf(ReceiptLineDraft()).toMutableStateList() }
    val taxes = rememberSaveable(saver = taxesSaver) { mutableListOf(ReceiptTaxDraft(taxName)).toMutableStateList() }
    var total by rememberSaveable { mutableStateOf("") }
    var card by rememberSaveable { mutableStateOf("") }
    var refused by rememberSaveable { mutableStateOf<String?>(null) }

    val ctx = shown
    val day = date?.let(LocalDate::parse) ?: ctx?.today
    val sum = EntryWords.sum(lines.map { EntryWords.Line(it.amount, it.discount) }, taxes.map { it.amount }, total)
    val valid = ctx != null && day != null && day <= ctx.today && store.isNotBlank() &&
        lines.all { it.text.isNotBlank() } && (EntryWords.cents(total) ?: 0) > 0 &&
        sum is EntryWords.Sum.Of && sum.addsUp && (card.isEmpty() || lastFour.matches(card))

    fun add() {
        if (!valid || ctx == null || day == null) return
        refused = null
        val receipt = receiptJson(store.trim(), day, lines, taxes, total, card, ctx)
        sender.send(JSONObject().put("call", "addReceipt").put("receipt", receipt), onRefused = { refused = it }) { result ->
            onDone(result?.let { addedText(context, store.trim(), it) })
        }
    }

    EntryStepEnded(model, sender)
    EntryFrame(
        title = stringResource(R.string.receipt_title),
        subtitle = stringResource(R.string.receipt_subtitle),
        action = stringResource(R.string.receipt_add),
        enabled = valid && !sender.waiting,
        loading = ctx == null,
        notice = notice,
        onClose = onClose,
        onAction = ::add,
    ) {
        if (ctx == null || day == null) return@EntryFrame
        EntryTextField(stringResource(R.string.receipt_store), store, { store = it },
            stringResource(R.string.receipt_store_hint), "receiptStore")
        EntryDateField(day, ctx.today) { date = it.toString() }

        Heading(stringResource(R.string.receipt_lines))
        lines.forEachIndexed { i, line ->
            LineFields(
                index = i,
                line = line,
                categories = ctx.categories,
                removable = lines.size > 1,
                onChange = { lines[i] = it },
                onRemove = { lines.removeAt(i) },
            )
            HorizontalDivider()
        }
        TextButton(onClick = { lines.add(ReceiptLineDraft()) }, modifier = Modifier.testTag("receiptAddLine")) {
            Icon(Icons.Filled.Add, contentDescription = null)
            Text(stringResource(R.string.receipt_add_line), modifier = Modifier.padding(start = 8.dp))
        }

        Heading(stringResource(R.string.receipt_taxes))
        taxes.forEachIndexed { i, tax ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    EntryTextField(stringResource(R.string.receipt_tax_name), tax.name, { taxes[i] = tax.copy(name = it) },
                        null, "receiptTaxName:$i")
                    EntryAmountField(stringResource(R.string.receipt_tax_amount, tax.name.ifBlank { taxName }), tax.amount,
                        { taxes[i] = tax.copy(amount = it) }, "receiptTax:$i")
                }
                IconButton(onClick = { taxes.removeAt(i) }) {
                    Icon(Icons.Filled.Delete,
                        contentDescription = stringResource(R.string.receipt_remove_tax, tax.name.ifBlank { taxName }))
                }
            }
        }
        TextButton(onClick = { taxes.add(ReceiptTaxDraft(taxName)) }, modifier = Modifier.testTag("receiptAddTax")) {
            Icon(Icons.Filled.Add, contentDescription = null)
            Text(stringResource(if (taxes.isEmpty()) R.string.receipt_add_tax else R.string.receipt_add_another_tax),
                modifier = Modifier.padding(start = 8.dp))
        }

        EntryAmountField(stringResource(R.string.receipt_total), total, { total = it }, "receiptTotal")
        AddsUp(sum)

        OutlinedTextField(
            value = card,
            onValueChange = { typed -> card = typed.filter(Char::isDigit).take(4) },
            label = { Text(stringResource(R.string.receipt_card)) },
            supportingText = { Text(stringResource(R.string.receipt_card_hint)) },
            singleLine = true,
            isError = card.isNotEmpty() && !lastFour.matches(card),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
            modifier = Modifier.fillMaxWidth().testTag("receiptCard"),
        )
        refused?.let { EntryProblem(it) }
    }
}

@Composable
private fun Heading(text: String) {
    Text(text, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
}

@Composable
private fun LineFields(
    index: Int,
    line: ReceiptLineDraft,
    categories: List<EntryContext.Category>,
    removable: Boolean,
    onChange: (ReceiptLineDraft) -> Unit,
    onRemove: () -> Unit,
) {
    val number = index + 1
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            EntryTextField(stringResource(R.string.receipt_line_text, number), line.text, { onChange(line.copy(text = it)) },
                stringResource(R.string.receipt_line_hint), "receiptLine:$index", Modifier.weight(1f))
            if (removable) {
                IconButton(onClick = onRemove) {
                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.receipt_remove_line, number))
                }
            }
        }
        EntryAmountField(stringResource(R.string.receipt_line_amount, number), line.amount,
            { onChange(line.copy(amount = it)) }, "receiptAmount:$index")
        // One toggle with its words, so TalkBack reads them and a tap on them ticks it.
        Row(
            Modifier.fillMaxWidth().toggleable(line.discount, role = Role.Checkbox) { onChange(line.copy(discount = it)) }
                .testTag("receiptDiscount:$index"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Checkbox(checked = line.discount, onCheckedChange = null, modifier = Modifier.padding(12.dp))
            Text(stringResource(R.string.receipt_discount), style = MaterialTheme.typography.bodyMedium)
        }
        EntryPicker(stringResource(R.string.receipt_line_category, number), categories.map { it.id to it.path },
            line.categoryID, "receiptCategory:$index", none = stringResource(R.string.receipt_category_as_item)) {
            onChange(line.copy(categoryID = it))
        }
    }
}

/** Whether the lines and taxes add up to the total, said as it changes so TalkBack explains a greyed-out Add. */
@Composable
private fun AddsUp(sum: EntryWords.Sum) {
    if (sum !is EntryWords.Sum.Of) return
    val text = if (sum.addsUp) {
        stringResource(R.string.receipt_adds_up)
    } else {
        stringResource(R.string.receipt_doesnt_add_up, EntryWords.money(sum.lines), EntryWords.money(sum.total))
    }
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = if (sum.addsUp) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error,
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag("receiptSum"),
    )
}

/** The receipt in the receipt file format (docs/receipt-format.md): lines as printed, dollars exact from cents. */
private fun receiptJson(
    store: String,
    day: LocalDate,
    lines: List<ReceiptLineDraft>,
    taxes: List<ReceiptTaxDraft>,
    total: String,
    card: String,
    ctx: EntryContext,
): JSONObject {
    val items = JSONArray()
    for (line in lines) {
        val cents = EntryWords.cents(line.amount) ?: 0
        val item = JSONObject().put("text", line.text.trim()).put("amount", EntryWords.dollars(if (line.discount) -cents else cents))
        ctx.categories.firstOrNull { it.id == line.categoryID }?.let { item.put("category", it.path) }
        items.put(item)
    }
    val taxed = JSONArray()
    for (tax in taxes.filter { it.amount.isNotBlank() }) {
        taxed.put(JSONObject().put("name", tax.name.trim()).put("amount", EntryWords.dollars(EntryWords.cents(tax.amount) ?: 0)))
    }
    val receipt = JSONObject().put("format", "finances-receipt").put("version", 1).put("store", store)
        .put("date", day.toString()).put("lines", items).put("taxes", taxed)
        .put("total", EntryWords.dollars(EntryWords.cents(total) ?: 0)).put("source", "Financy on Android")
    if (card.isNotEmpty()) receipt.put("payment", JSONObject().put("last4", card))
    return receipt
}

/** What became of the receipt: matched to its purchase, waiting for its statement, or replacing one added before. */
private fun addedText(context: android.content.Context, store: String, result: JSONObject): EntryDone {
    val kind = result.optJSONObject("receipt")?.optString("kind")
    val message = context.getString(
        when (kind) {
            "matched" -> R.string.receipt_matched
            "updated" -> R.string.receipt_updated
            else -> R.string.receipt_waiting
        },
        store,
    )
    return EntryDone(message, result.optString("undo").ifEmpty { null })
}
