package io.github.rjdestigter.financy.ui

import android.net.Uri
import androidx.annotation.StringRes
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.ShoppingCart
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.rjdestigter.financy.AppState
import io.github.rjdestigter.financy.Household
import io.github.rjdestigter.financy.HouseholdModel
import io.github.rjdestigter.financy.R
import io.github.rjdestigter.financy.engine.Answer
import kotlinx.coroutines.launch
import org.json.JSONObject

/** The tabs, each filled by its own issue: Overview #428, Coming up #429, Cash flow #430, Budget #431. */
enum class Tab(@StringRes val label: Int, @StringRes val empty: Int, val icon: ImageVector) {
    Overview(R.string.tab_overview, R.string.empty_overview, Icons.Filled.Home),
    ComingUp(R.string.tab_coming_up, R.string.empty_coming_up, Icons.Filled.DateRange),
    CashFlow(R.string.tab_cash_flow, R.string.empty_cash_flow, Icons.AutoMirrored.Filled.List),
    Budget(R.string.tab_budget, R.string.empty_budget, Icons.Filled.ShoppingCart),
}

@Composable
fun FinancyApp(model: HouseholdModel, onOpenFile: () -> Unit, onSaveCopy: (name: String, beside: Uri?) -> Unit) {
    val state by model.state.collectAsStateWithLifecycle()
    val household = state.household
    val notice: @Composable () -> Unit = {
        Notice(state, onDismiss = model::dismissMessage, onSaveCopy = {
            state.pendingCopy?.let { onSaveCopy(it.name, (household as? Household.Shared)?.uri) }
        })
    }
    if (household == null) {
        StartScreen(opening = state.opening, onOpenFile = onOpenFile, onDemo = model::openDemo, notice = notice)
    } else {
        HouseholdScreen(model, household, onClose = model::close, notice = notice)
    }
}

@Composable
private fun StartScreen(opening: Boolean, onOpenFile: () -> Unit, onDemo: () -> Unit, notice: @Composable () -> Unit) {
    Scaffold { padding ->
        Column(
            Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            notice()
            Text(stringResource(R.string.app_name), style = MaterialTheme.typography.headlineLarge)
            Text(
                stringResource(R.string.start_explainer),
                style = MaterialTheme.typography.bodyLarge,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 360.dp),
            )
            if (opening) {
                CircularProgressIndicator()
            } else {
                Button(onClick = onOpenFile, modifier = Modifier.widthIn(min = 280.dp)) {
                    Text(stringResource(R.string.open_file))
                }
                OutlinedButton(onClick = onDemo, modifier = Modifier.widthIn(min = 280.dp)) {
                    Text(stringResource(R.string.try_demo))
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HouseholdScreen(model: HouseholdModel, household: Household, onClose: () -> Unit, notice: @Composable () -> Unit) {
    var tab by rememberSaveable { mutableStateOf(Tab.Overview) }
    // The account Cash flow shows: null for its first chequing account. Overview sets it to open a tapped account.
    var cashFlowAccount by rememberSaveable(household.session) { mutableStateOf<String?>(null) }
    // The add button's form, open over the tabs; the tab shown underneath is read afresh when it closes.
    var form by rememberSaveable { mutableStateOf<EntryForm?>(null) }
    // Bumped by an Undo from the add button's snackbar, so the tab shown reads the household again.
    var revision by remember { mutableIntStateOf(0) }
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var showAdd by remember { mutableStateOf(true) }
    // Out of the way while a list scrolls down, so it covers no row's buttons; back on scrolling up.
    val hideOnScroll = remember {
        object : NestedScrollConnection {
            override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                if (available.y < -1f) showAdd = false else if (available.y > 1f) showAdd = true
                return Offset.Zero
            }
        }
    }

    // Back on every tab: one without a list (or one not scrolled yet) has no way to bring it back.
    LaunchedEffect(tab) { showAdd = true }

    // A form's save ended: close that form, and say what it did with Undo while its household is still the one open.
    val entries: EntryModel = viewModel()
    val ended by entries.ended.collectAsStateWithLifecycle()
    LaunchedEffect(ended) {
        val end = ended ?: return@LaunchedEffect
        entries.handled()
        // Closed also when a newer file opened meanwhile: its notice says what happened.
        if (form == end.form) form = null
        showAdd = true
    }
    // The snackbar stays in EntryModel until it goes, so after a rotation it shows again with its Undo.
    val said by entries.said.collectAsStateWithLifecycle()
    LaunchedEffect(said) {
        val shown = said ?: return@LaunchedEffect
        if (shown.session != household.session) return@LaunchedEffect entries.heard()
        snackbar.currentSnackbarData?.dismiss()
        val undo = shown.done.undo
        val action = undo?.let { context.getString(R.string.entry_undo) }
        val answer = snackbar.showSnackbar(shown.done.message, action, withDismissAction = true, duration = SnackbarDuration.Long)
        if (answer == SnackbarResult.ActionPerformed && undo != null && model.state.value.household?.session == shown.session) {
            // Read again also when the write after it fails: the engine has undone it either way.
            model.change(JSONObject().put("call", "undo").put("token", undo), failed = { revision++ }) { undone ->
                revision++
                if (undone is Answer.Refused) scope.launch { snackbar.showSnackbar(undone.message, withDismissAction = true) }
            }
        }
        entries.heard()
    }

    when (form) {
        EntryForm.Transaction -> return EntryScreen(model, entries, household, notice, onClose = { form = null })
        EntryForm.Receipt -> return ReceiptScreen(model, entries, household, notice, onClose = { form = null })
        null -> {}
    }
    val title = when (household) {
        is Household.Demo -> stringResource(R.string.demo_household)
        is Household.Shared -> household.name
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title) },
                actions = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
            )
        },
        bottomBar = {
            NavigationBar {
                for (t in Tab.entries) {
                    NavigationBarItem(
                        selected = t == tab,
                        onClick = { tab = t },
                        icon = { Icon(t.icon, contentDescription = null) },
                        label = { Text(stringResource(t.label)) },
                    )
                }
            }
        },
        floatingActionButton = {
            AddButton(visible = showAdd, onPick = {
                entries.opened()
                form = it
            })
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        // Coming up has its own snackbar at the bottom: room below it, so the add button never covers it.
        val clear = if (tab == Tab.ComingUp) ADD_BUTTON_ROOM else 0.dp
        Column(Modifier.fillMaxSize().padding(padding).padding(16.dp).padding(bottom = clear).nestedScroll(hideOnScroll)) {
            notice()
            key(revision) { when (tab) {
                // A tapped account opens Cash flow on it.
                Tab.Overview -> OverviewScreen(household, onOpenAccount = {
                    cashFlowAccount = it
                    tab = Tab.CashFlow
                })
                Tab.ComingUp -> ComingUpScreen(household)
                Tab.CashFlow -> CashFlowScreen(model, household, cashFlowAccount) { cashFlowAccount = it }
                Tab.Budget -> BudgetScreen(household.session, model::change)
                else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        stringResource(tab.empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            } }
        }
    }
}

/** The add button's height and its margin: what Coming up leaves free under its own snackbar. */
private val ADD_BUTTON_ROOM = 72.dp

/** One add button on every tab: record a transaction, or add a receipt. */
@Composable
private fun AddButton(visible: Boolean, onPick: (EntryForm) -> Unit) {
    var open by remember { mutableStateOf(false) }
    AnimatedVisibility(visible, enter = scaleIn(), exit = scaleOut()) {
        Box {
            FloatingActionButton(onClick = { open = true }, modifier = Modifier.testTag("add")) {
                Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.entry_add_spoken))
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.entry_title)) },
                    onClick = {
                        open = false
                        onPick(EntryForm.Transaction)
                    },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.receipt_title)) },
                    onClick = {
                        open = false
                        onPick(EntryForm.Receipt)
                    },
                )
            }
        }
    }
}

/** The message to show, and "Save the copy" for as long as a save waits on the phone, message dismissed or not. */
@Composable
private fun Notice(state: AppState, onDismiss: () -> Unit, onSaveCopy: () -> Unit) {
    val message = state.message ?: state.pendingCopy?.let { stringResource(R.string.copy_waiting) } ?: return
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(message, style = MaterialTheme.typography.bodyMedium)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                if (state.pendingCopy != null) {
                    TextButton(onClick = onSaveCopy) { Text(stringResource(R.string.save_copy)) }
                }
                if (state.message != null) {
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.ok)) }
                }
            }
        }
    }
}
