import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_da.dart';
import 'app_localizations_en.dart';
import 'app_localizations_it.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    ...GlobalMaterialLocalizations.delegates,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('da'),
    Locale('en'),
    Locale('it')
  ];

  /// No description provided for @navDishes.
  ///
  /// In it, this message translates to:
  /// **'Piatti'**
  String get navDishes;

  /// No description provided for @navPlan.
  ///
  /// In it, this message translates to:
  /// **'Piano'**
  String get navPlan;

  /// No description provided for @navList.
  ///
  /// In it, this message translates to:
  /// **'Lista'**
  String get navList;

  /// No description provided for @navIngredients.
  ///
  /// In it, this message translates to:
  /// **'Ingredienti'**
  String get navIngredients;

  /// No description provided for @cancel.
  ///
  /// In it, this message translates to:
  /// **'Annulla'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In it, this message translates to:
  /// **'Salva'**
  String get save;

  /// No description provided for @add.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi'**
  String get add;

  /// No description provided for @delete.
  ///
  /// In it, this message translates to:
  /// **'Elimina'**
  String get delete;

  /// No description provided for @close.
  ///
  /// In it, this message translates to:
  /// **'Chiudi'**
  String get close;

  /// No description provided for @confirm.
  ///
  /// In it, this message translates to:
  /// **'Conferma'**
  String get confirm;

  /// No description provided for @name.
  ///
  /// In it, this message translates to:
  /// **'Nome'**
  String get name;

  /// No description provided for @required.
  ///
  /// In it, this message translates to:
  /// **'Obbligatorio'**
  String get required;

  /// No description provided for @edit.
  ///
  /// In it, this message translates to:
  /// **'Modifica'**
  String get edit;

  /// No description provided for @qb.
  ///
  /// In it, this message translates to:
  /// **'q.b.'**
  String get qb;

  /// No description provided for @quantoBasta.
  ///
  /// In it, this message translates to:
  /// **'quanto basta'**
  String get quantoBasta;

  /// No description provided for @bootstrapMissingConfig.
  ///
  /// In it, this message translates to:
  /// **'Configurazione mancante. Lancia con --dart-define per SUPABASE_URL, SUPABASE_ANON_KEY e POWERSYNC_URL.'**
  String get bootstrapMissingConfig;

  /// No description provided for @bootstrapError.
  ///
  /// In it, this message translates to:
  /// **'Errore di avvio'**
  String get bootstrapError;

  /// No description provided for @bootstrapErrorGeneric.
  ///
  /// In it, this message translates to:
  /// **'Si è verificato un errore imprevisto all\'avvio. Controlla la connessione e riavvia l\'app.'**
  String get bootstrapErrorGeneric;

  /// Startup error: Supabase refused the CAPTCHA token of the first anonymous sign-in (P1.3).
  ///
  /// In it, this message translates to:
  /// **'La verifica anti-robot non è andata a buon fine o è scaduta. Ripetila per continuare.'**
  String get bootstrapCaptchaFailed;

  /// No description provided for @bootstrapCaptchaRetry.
  ///
  /// In it, this message translates to:
  /// **'Ripeti la verifica'**
  String get bootstrapCaptchaRetry;

  /// No description provided for @settingsTitle.
  ///
  /// In it, this message translates to:
  /// **'Impostazioni'**
  String get settingsTitle;

  /// No description provided for @settingsPlanning.
  ///
  /// In it, this message translates to:
  /// **'Pianificazione'**
  String get settingsPlanning;

  /// No description provided for @settingsDefaultGuests.
  ///
  /// In it, this message translates to:
  /// **'Commensali predefiniti'**
  String get settingsDefaultGuests;

  /// No description provided for @settingsDefaultGuestsSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Valore iniziale di ogni nuova serata'**
  String get settingsDefaultGuestsSubtitle;

  /// No description provided for @settingsWeekStart.
  ///
  /// In it, this message translates to:
  /// **'Inizio settimana'**
  String get settingsWeekStart;

  /// No description provided for @settingsCatalogs.
  ///
  /// In it, this message translates to:
  /// **'Cataloghi'**
  String get settingsCatalogs;

  /// No description provided for @settingsCoursesVocabulary.
  ///
  /// In it, this message translates to:
  /// **'Vocabolario portate'**
  String get settingsCoursesVocabulary;

  /// No description provided for @settingsDevices.
  ///
  /// In it, this message translates to:
  /// **'Dispositivi'**
  String get settingsDevices;

  /// No description provided for @settingsPairDevice.
  ///
  /// In it, this message translates to:
  /// **'Abbina un dispositivo'**
  String get settingsPairDevice;

  /// No description provided for @settingsPairDeviceSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Condividi i dati con un secondo telefono'**
  String get settingsPairDeviceSubtitle;

  /// No description provided for @settingsSync.
  ///
  /// In it, this message translates to:
  /// **'Sincronizzazione'**
  String get settingsSync;

  /// No description provided for @settingsSyncSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Stato della sincronizzazione tra dispositivi'**
  String get settingsSyncSubtitle;

  /// No description provided for @settingsMaintenance.
  ///
  /// In it, this message translates to:
  /// **'Manutenzione'**
  String get settingsMaintenance;

  /// No description provided for @settingsBuildVersion.
  ///
  /// In it, this message translates to:
  /// **'Versione build'**
  String get settingsBuildVersion;

  /// No description provided for @settingsBuildUpToDate.
  ///
  /// In it, this message translates to:
  /// **'Sei già alla versione più recente'**
  String get settingsBuildUpToDate;

  /// No description provided for @settingsBuildUpdating.
  ///
  /// In it, this message translates to:
  /// **'Nuova versione trovata: aggiornamento in corso…'**
  String get settingsBuildUpdating;

  /// No description provided for @settingsBuildCheckFailed.
  ///
  /// In it, this message translates to:
  /// **'Controllo non riuscito: riprova quando sei online'**
  String get settingsBuildCheckFailed;

  /// No description provided for @settingsUpdateApp.
  ///
  /// In it, this message translates to:
  /// **'Aggiorna l\'app'**
  String get settingsUpdateApp;

  /// No description provided for @settingsUpdateAppSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Scarica l\'ultima versione e ricarica'**
  String get settingsUpdateAppSubtitle;

  /// No description provided for @settingsUpdateAppConfirm.
  ///
  /// In it, this message translates to:
  /// **'L\'app si ricarica per prendere l\'ultima versione pubblicata. I tuoi dati restano al loro posto.'**
  String get settingsUpdateAppConfirm;

  /// No description provided for @settingsReimportRecipes.
  ///
  /// In it, this message translates to:
  /// **'Rilancia import ricette'**
  String get settingsReimportRecipes;

  /// No description provided for @settingsReimportRecipesSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiunge le ricette del pacchetto che mancano'**
  String get settingsReimportRecipesSubtitle;

  /// No description provided for @settingsReimportRunning.
  ///
  /// In it, this message translates to:
  /// **'Import in corso…'**
  String get settingsReimportRunning;

  /// No description provided for @settingsReimportNothing.
  ///
  /// In it, this message translates to:
  /// **'Nessuna ricetta nuova: sono già tutte in catalogo.'**
  String get settingsReimportNothing;

  /// No description provided for @settingsReimportNoBatch.
  ///
  /// In it, this message translates to:
  /// **'Questa build non include un pacchetto di ricette: non c’è nulla da importare.'**
  String get settingsReimportNoBatch;

  /// No description provided for @settingsReimportError.
  ///
  /// In it, this message translates to:
  /// **'Import non riuscito. Controlla la console per il dettaglio.'**
  String get settingsReimportError;

  /// No description provided for @settingsReimportDone.
  ///
  /// In it, this message translates to:
  /// **'{created, plural, =1{1 ricetta aggiunta} other{{created} ricette aggiunte}}, {skipped} già presenti.'**
  String settingsReimportDone(int created, int skipped);

  /// No description provided for @settingsLanguage.
  ///
  /// In it, this message translates to:
  /// **'Lingua'**
  String get settingsLanguage;

  /// No description provided for @settingsLanguageSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Lingua dell\'interfaccia'**
  String get settingsLanguageSubtitle;

  /// No description provided for @languageSystem.
  ///
  /// In it, this message translates to:
  /// **'Sistema'**
  String get languageSystem;

  /// No description provided for @languageIt.
  ///
  /// In it, this message translates to:
  /// **'Italiano'**
  String get languageIt;

  /// No description provided for @languageEn.
  ///
  /// In it, this message translates to:
  /// **'English'**
  String get languageEn;

  /// No description provided for @languageDa.
  ///
  /// In it, this message translates to:
  /// **'Dansk'**
  String get languageDa;

  /// No description provided for @dishesSearchHint.
  ///
  /// In it, this message translates to:
  /// **'Cerca un piatto'**
  String get dishesSearchHint;

  /// No description provided for @dishesEmptyState.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto ancora.\nTocca + per creare il primo.'**
  String get dishesEmptyState;

  /// No description provided for @dishesNoResults.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto trovato.'**
  String get dishesNoResults;

  /// No description provided for @filterAll.
  ///
  /// In it, this message translates to:
  /// **'Tutti'**
  String get filterAll;

  /// No description provided for @dishesFilterTitle.
  ///
  /// In it, this message translates to:
  /// **'Filtri'**
  String get dishesFilterTitle;

  /// No description provided for @dishesFilterReset.
  ///
  /// In it, this message translates to:
  /// **'Azzera filtri'**
  String get dishesFilterReset;

  /// No description provided for @dishesResultCount.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 piatto} other{{count} piatti}}'**
  String dishesResultCount(int count);

  /// No description provided for @dishesSortLabel.
  ///
  /// In it, this message translates to:
  /// **'Ordina per'**
  String get dishesSortLabel;

  /// No description provided for @dishEditorNewTitle.
  ///
  /// In it, this message translates to:
  /// **'Nuovo piatto'**
  String get dishEditorNewTitle;

  /// No description provided for @dishEditorEditTitle.
  ///
  /// In it, this message translates to:
  /// **'Modifica piatto'**
  String get dishEditorEditTitle;

  /// No description provided for @dishEditorNameLabel.
  ///
  /// In it, this message translates to:
  /// **'Nome del piatto'**
  String get dishEditorNameLabel;

  /// No description provided for @dishEditorRecipeUrl.
  ///
  /// In it, this message translates to:
  /// **'Link alla ricetta'**
  String get dishEditorRecipeUrl;

  /// No description provided for @dishEditorRecipeSource.
  ///
  /// In it, this message translates to:
  /// **'Sorgente'**
  String get dishEditorRecipeSource;

  /// No description provided for @dishEditorRecipeSourceHelper.
  ///
  /// In it, this message translates to:
  /// **'Da dove viene la ricetta (sito o raccolta)'**
  String get dishEditorRecipeSourceHelper;

  /// No description provided for @dishEditorInvalidRecipeUrl.
  ///
  /// In it, this message translates to:
  /// **'Link non valido: usa un indirizzo http(s).'**
  String get dishEditorInvalidRecipeUrl;

  /// No description provided for @dishEditorNameRequired.
  ///
  /// In it, this message translates to:
  /// **'Inserisci il nome del piatto'**
  String get dishEditorNameRequired;

  /// No description provided for @dishEditorInvalidQty.
  ///
  /// In it, this message translates to:
  /// **'Quantità non valida per {name}'**
  String dishEditorInvalidQty(String name);

  /// No description provided for @dishEditorSaveError.
  ///
  /// In it, this message translates to:
  /// **'Errore nel salvataggio del piatto'**
  String get dishEditorSaveError;

  /// No description provided for @dishEditorDeleteError.
  ///
  /// In it, this message translates to:
  /// **'Errore nell\'eliminazione del piatto'**
  String get dishEditorDeleteError;

  /// No description provided for @dishEditorDifficulty.
  ///
  /// In it, this message translates to:
  /// **'Difficoltà'**
  String get dishEditorDifficulty;

  /// No description provided for @dishEditorTime.
  ///
  /// In it, this message translates to:
  /// **'Tempo'**
  String get dishEditorTime;

  /// No description provided for @dishEditorIngredients.
  ///
  /// In it, this message translates to:
  /// **'Ingredienti'**
  String get dishEditorIngredients;

  /// No description provided for @dishEditorQuantitiesNote.
  ///
  /// In it, this message translates to:
  /// **'Le quantità sono per 4 persone'**
  String get dishEditorQuantitiesNote;

  /// No description provided for @dishEditorNoIngredients.
  ///
  /// In it, this message translates to:
  /// **'Nessun ingrediente aggiunto.'**
  String get dishEditorNoIngredients;

  /// No description provided for @dishEditorCourse.
  ///
  /// In it, this message translates to:
  /// **'Portata'**
  String get dishEditorCourse;

  /// No description provided for @dishEditorNoCoursesDefined.
  ///
  /// In it, this message translates to:
  /// **'Nessuna portata definita. Aggiungile in Impostazioni → Vocabolario portate.'**
  String get dishEditorNoCoursesDefined;

  /// No description provided for @dishEditorCreateIngredient.
  ///
  /// In it, this message translates to:
  /// **'Crea nuovo ingrediente'**
  String get dishEditorCreateIngredient;

  /// No description provided for @dishEditorSimilarExisting.
  ///
  /// In it, this message translates to:
  /// **'Ingredienti simili esistenti'**
  String get dishEditorSimilarExisting;

  /// No description provided for @dishEditorSimilarExistingMessage.
  ///
  /// In it, this message translates to:
  /// **'Esistono già ingredienti simili nel catalogo:'**
  String get dishEditorSimilarExistingMessage;

  /// No description provided for @dishEditorCreateAnyway.
  ///
  /// In it, this message translates to:
  /// **'Crea comunque'**
  String get dishEditorCreateAnyway;

  /// No description provided for @dishEditorCatalogEmpty.
  ///
  /// In it, this message translates to:
  /// **'Il catalogo è vuoto. Crea il primo ingrediente.'**
  String get dishEditorCatalogEmpty;

  /// No description provided for @planPrevWeekEmpty.
  ///
  /// In it, this message translates to:
  /// **'La settimana precedente è vuota.'**
  String get planPrevWeekEmpty;

  /// No description provided for @planWeekNotEmpty.
  ///
  /// In it, this message translates to:
  /// **'Questa settimana non è vuota'**
  String get planWeekNotEmpty;

  /// No description provided for @planWeekNotEmptyMessage.
  ///
  /// In it, this message translates to:
  /// **'Vuoi sostituire i piatti esistenti o aggiungere quelli della settimana precedente?'**
  String get planWeekNotEmptyMessage;

  /// No description provided for @planMerge.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi'**
  String get planMerge;

  /// No description provided for @planReplace.
  ///
  /// In it, this message translates to:
  /// **'Sostituisci'**
  String get planReplace;

  /// No description provided for @planWeekCopied.
  ///
  /// In it, this message translates to:
  /// **'Settimana copiata.'**
  String get planWeekCopied;

  /// No description provided for @planCopyPrevWeek.
  ///
  /// In it, this message translates to:
  /// **'Copia settimana precedente'**
  String get planCopyPrevWeek;

  /// No description provided for @planNoDishes.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto'**
  String get planNoDishes;

  /// No description provided for @planGuests.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 commensale} other{{count} commensali}}'**
  String planGuests(int count);

  /// No description provided for @planWeekLabel.
  ///
  /// In it, this message translates to:
  /// **'Settimana {week} · {year}'**
  String planWeekLabel(int week, int year);

  /// No description provided for @planToday.
  ///
  /// In it, this message translates to:
  /// **'Oggi'**
  String get planToday;

  /// No description provided for @dayGuests.
  ///
  /// In it, this message translates to:
  /// **'Commensali'**
  String get dayGuests;

  /// No description provided for @dayAddDish.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi piatto'**
  String get dayAddDish;

  /// No description provided for @dayEmptyState.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto per questa cena.\nTocca \"Aggiungi piatto\" per iniziare.'**
  String get dayEmptyState;

  /// No description provided for @listGenerateError.
  ///
  /// In it, this message translates to:
  /// **'Errore nella generazione della lista'**
  String get listGenerateError;

  /// No description provided for @dayLoadError.
  ///
  /// In it, this message translates to:
  /// **'Impossibile aprire questa cena.'**
  String get dayLoadError;

  /// No description provided for @retry.
  ///
  /// In it, this message translates to:
  /// **'Riprova'**
  String get retry;

  /// No description provided for @pickerTitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi piatti'**
  String get pickerTitle;

  /// No description provided for @pickerAddCount.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi ({count})'**
  String pickerAddCount(int count);

  /// No description provided for @pickerEmptyCatalog.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto nel catalogo.'**
  String get pickerEmptyCatalog;

  /// No description provided for @pickerAlreadyInDinner.
  ///
  /// In it, this message translates to:
  /// **'Già in questa cena'**
  String get pickerAlreadyInDinner;

  /// No description provided for @listThisWeek.
  ///
  /// In it, this message translates to:
  /// **'Questa settimana'**
  String get listThisWeek;

  /// No description provided for @listNextWeek.
  ///
  /// In it, this message translates to:
  /// **'Settimana prossima'**
  String get listNextWeek;

  /// No description provided for @listEmpty.
  ///
  /// In it, this message translates to:
  /// **'Ancora niente in lista.\nPianifica qualche cena e ci penso io.'**
  String get listEmpty;

  /// No description provided for @listGeneratedEmpty.
  ///
  /// In it, this message translates to:
  /// **'Lo strato generato è vuoto: il piano di questa settimana non ha piatti con ingredienti.'**
  String get listGeneratedEmpty;

  /// No description provided for @listModified.
  ///
  /// In it, this message translates to:
  /// **'modificato'**
  String get listModified;

  /// No description provided for @listRemoved.
  ///
  /// In it, this message translates to:
  /// **'rimosso'**
  String get listRemoved;

  /// No description provided for @listManualAdds.
  ///
  /// In it, this message translates to:
  /// **'AGGIUNTE MANUALI'**
  String get listManualAdds;

  /// No description provided for @listManualBadge.
  ///
  /// In it, this message translates to:
  /// **'manuale'**
  String get listManualBadge;

  /// No description provided for @listEditQty.
  ///
  /// In it, this message translates to:
  /// **'Modifica quantità'**
  String get listEditQty;

  /// No description provided for @listRemoveFromList.
  ///
  /// In it, this message translates to:
  /// **'Rimuovi dalla lista'**
  String get listRemoveFromList;

  /// No description provided for @listRestoreCalculated.
  ///
  /// In it, this message translates to:
  /// **'Ripristina valore calcolato'**
  String get listRestoreCalculated;

  /// No description provided for @listQtyDialogTitle.
  ///
  /// In it, this message translates to:
  /// **'Quantità — {name}'**
  String listQtyDialogTitle(String name);

  /// No description provided for @listManualTitle.
  ///
  /// In it, this message translates to:
  /// **'Voce manuale'**
  String get listManualTitle;

  /// No description provided for @listQtyLabel.
  ///
  /// In it, this message translates to:
  /// **'Quantità (opzionale)'**
  String get listQtyLabel;

  /// No description provided for @listUnitLabel.
  ///
  /// In it, this message translates to:
  /// **'Unità (opz.)'**
  String get listUnitLabel;

  /// No description provided for @listManualAdd.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi'**
  String get listManualAdd;

  /// No description provided for @listShowChecked.
  ///
  /// In it, this message translates to:
  /// **'Mostra spuntati'**
  String get listShowChecked;

  /// No description provided for @listHideChecked.
  ///
  /// In it, this message translates to:
  /// **'Nascondi spuntati'**
  String get listHideChecked;

  /// No description provided for @listCheckedSnack.
  ///
  /// In it, this message translates to:
  /// **'✓ {name}'**
  String listCheckedSnack(String name);

  /// No description provided for @listUndoCheck.
  ///
  /// In it, this message translates to:
  /// **'Annulla'**
  String get listUndoCheck;

  /// No description provided for @listHistoryTitle.
  ///
  /// In it, this message translates to:
  /// **'Storico lista'**
  String get listHistoryTitle;

  /// No description provided for @listHistoryEmpty.
  ///
  /// In it, this message translates to:
  /// **'Ancora nessuna modifica alla lista.'**
  String get listHistoryEmpty;

  /// No description provided for @listHistoryAdded.
  ///
  /// In it, this message translates to:
  /// **'Aggiunto'**
  String get listHistoryAdded;

  /// No description provided for @listHistoryRemoved.
  ///
  /// In it, this message translates to:
  /// **'Rimosso'**
  String get listHistoryRemoved;

  /// No description provided for @tagsTitle.
  ///
  /// In it, this message translates to:
  /// **'Vocabolario portate'**
  String get tagsTitle;

  /// No description provided for @tagsCourses.
  ///
  /// In it, this message translates to:
  /// **'Portate'**
  String get tagsCourses;

  /// No description provided for @tagsNewCourse.
  ///
  /// In it, this message translates to:
  /// **'Nuova portata'**
  String get tagsNewCourse;

  /// No description provided for @tagsRename.
  ///
  /// In it, this message translates to:
  /// **'Rinomina'**
  String get tagsRename;

  /// No description provided for @tagsInUse.
  ///
  /// In it, this message translates to:
  /// **'\"{name}\" è usato in {count, plural, =1{1 piatto} other{{count} piatti}}: rimuovilo prima da {count, plural, =1{quel piatto} other{quei piatti}}.'**
  String tagsInUse(String name, int count);

  /// No description provided for @tagsEmptyHint.
  ///
  /// In it, this message translates to:
  /// **'Nessuna portata. Esempi: Primo, Secondo, Contorno.'**
  String get tagsEmptyHint;

  /// No description provided for @ingredientFormNewTitle.
  ///
  /// In it, this message translates to:
  /// **'Nuovo ingrediente'**
  String get ingredientFormNewTitle;

  /// No description provided for @ingredientFormEditTitle.
  ///
  /// In it, this message translates to:
  /// **'Modifica ingrediente'**
  String get ingredientFormEditTitle;

  /// No description provided for @ingredientFormUnitLabel.
  ///
  /// In it, this message translates to:
  /// **'Unità di misura'**
  String get ingredientFormUnitLabel;

  /// No description provided for @ingredientFormUnitLocked.
  ///
  /// In it, this message translates to:
  /// **'Bloccata: l\'ingrediente è già usato in un piatto'**
  String get ingredientFormUnitLocked;

  /// No description provided for @ingredientFormQb.
  ///
  /// In it, this message translates to:
  /// **'Quanto basta'**
  String get ingredientFormQb;

  /// No description provided for @ingredientFormQbSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Senza quantità, non riscalato'**
  String get ingredientFormQbSubtitle;

  /// No description provided for @ingredientFormDepartment.
  ///
  /// In it, this message translates to:
  /// **'Reparto'**
  String get ingredientFormDepartment;

  /// No description provided for @ingredientFormDepartmentHelper.
  ///
  /// In it, this message translates to:
  /// **'Ordina la lista della spesa per reparto'**
  String get ingredientFormDepartmentHelper;

  /// No description provided for @ingredientFormDuplicateError.
  ///
  /// In it, this message translates to:
  /// **'Errore: esiste già un ingrediente con questo nome?'**
  String get ingredientFormDuplicateError;

  /// No description provided for @ingredientsAdded.
  ///
  /// In it, this message translates to:
  /// **'Ingrediente aggiunto'**
  String get ingredientsAdded;

  /// No description provided for @ingredientsEmptyState.
  ///
  /// In it, this message translates to:
  /// **'Nessun ingrediente ancora.\nTocca + per aggiungere il primo.'**
  String get ingredientsEmptyState;

  /// No description provided for @ingredientsUsageTitle.
  ///
  /// In it, this message translates to:
  /// **'\"{name}\" — dove è usato'**
  String ingredientsUsageTitle(String name);

  /// No description provided for @ingredientsNotUsed.
  ///
  /// In it, this message translates to:
  /// **'Non è usato in nessun piatto.'**
  String get ingredientsNotUsed;

  /// No description provided for @ingredientsUsedInCount.
  ///
  /// In it, this message translates to:
  /// **'\"{name}\" è usato in {count, plural, =1{1 piatto} other{{count} piatti}}: rimuovilo prima da {count, plural, =1{quel piatto} other{quei piatti}}.'**
  String ingredientsUsedInCount(String name, int count);

  /// No description provided for @ingredientsDeleted.
  ///
  /// In it, this message translates to:
  /// **'\"{name}\" eliminato.'**
  String ingredientsDeleted(String name);

  /// No description provided for @ingredientsNoMergeCandidates.
  ///
  /// In it, this message translates to:
  /// **'Nessun ingrediente con la stessa unità da unire.'**
  String get ingredientsNoMergeCandidates;

  /// No description provided for @ingredientsMergeTitle.
  ///
  /// In it, this message translates to:
  /// **'Unisci \"{name}\" in…'**
  String ingredientsMergeTitle(String name);

  /// No description provided for @ingredientsMergeSuccess.
  ///
  /// In it, this message translates to:
  /// **'\"{source}\" unito in \"{target}\".'**
  String ingredientsMergeSuccess(String source, String target);

  /// No description provided for @ingredientsMergeError.
  ///
  /// In it, this message translates to:
  /// **'Unione non riuscita: le unità devono coincidere.'**
  String get ingredientsMergeError;

  /// No description provided for @ingredientsUsage.
  ///
  /// In it, this message translates to:
  /// **'Dove è usato'**
  String get ingredientsUsage;

  /// No description provided for @ingredientsMergeDuplicate.
  ///
  /// In it, this message translates to:
  /// **'Unisci doppione'**
  String get ingredientsMergeDuplicate;

  /// No description provided for @pairingTitle.
  ///
  /// In it, this message translates to:
  /// **'Abbina un dispositivo'**
  String get pairingTitle;

  /// No description provided for @pairingShowCode.
  ///
  /// In it, this message translates to:
  /// **'Mostra codice'**
  String get pairingShowCode;

  /// No description provided for @pairingEnterCode.
  ///
  /// In it, this message translates to:
  /// **'Inserisci codice'**
  String get pairingEnterCode;

  /// No description provided for @pairingShowCodeInstructions.
  ///
  /// In it, this message translates to:
  /// **'Genera un codice e inquadralo con l\'altro telefono, oppure digitalo a mano.'**
  String get pairingShowCodeInstructions;

  /// No description provided for @pairingExpiresIn.
  ///
  /// In it, this message translates to:
  /// **'Scade tra {time}'**
  String pairingExpiresIn(String time);

  /// No description provided for @pairingGenerateError.
  ///
  /// In it, this message translates to:
  /// **'Impossibile generare il codice.'**
  String get pairingGenerateError;

  /// No description provided for @pairingGenerate.
  ///
  /// In it, this message translates to:
  /// **'Genera codice'**
  String get pairingGenerate;

  /// No description provided for @pairingGenerateNew.
  ///
  /// In it, this message translates to:
  /// **'Genera nuovo codice'**
  String get pairingGenerateNew;

  /// No description provided for @pairingEnterCodeInstructions.
  ///
  /// In it, this message translates to:
  /// **'Inserisci il codice mostrato sull\'altro telefono.'**
  String get pairingEnterCodeInstructions;

  /// No description provided for @pairingSuccess.
  ///
  /// In it, this message translates to:
  /// **'Dispositivo abbinato. Sincronizzazione in corso…'**
  String get pairingSuccess;

  /// No description provided for @pairingError.
  ///
  /// In it, this message translates to:
  /// **'Abbinamento non riuscito.'**
  String get pairingError;

  /// No description provided for @pairingJoin.
  ///
  /// In it, this message translates to:
  /// **'Unisciti'**
  String get pairingJoin;

  /// No description provided for @pairingHasDataTitle.
  ///
  /// In it, this message translates to:
  /// **'Questo telefono ha già dei dati'**
  String get pairingHasDataTitle;

  /// No description provided for @pairingHasDataDishes.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 piatto creato a mano} other{{count} piatti creati a mano}}'**
  String pairingHasDataDishes(int count);

  /// No description provided for @pairingHasDataDinners.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 cena pianificata} other{{count} cene pianificate}}'**
  String pairingHasDataDinners(int count);

  /// No description provided for @pairingHasDataDiscard.
  ///
  /// In it, this message translates to:
  /// **'Unendoti all\'altro telefono, i dati di questo telefono verranno eliminati definitivamente e vedrai quelli dell\'altro.'**
  String get pairingHasDataDiscard;

  /// No description provided for @pairingHasDataShared.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{Questi dati non verranno eliminati: restano sull\'altro dispositivo che li condivide, ma da questo telefono non li vedrai più.} other{Questi dati non verranno eliminati: restano sugli altri {count} dispositivi che li condividono, ma da questo telefono non li vedrai più.}}'**
  String pairingHasDataShared(int count);

  /// No description provided for @pairingHasDataWrongPhone.
  ///
  /// In it, this message translates to:
  /// **'Se sono questi i dati da tenere, annulla e fai il contrario: genera il codice su questo telefono e inseriscilo sull\'altro.'**
  String get pairingHasDataWrongPhone;

  /// No description provided for @pairingDiscardAndJoin.
  ///
  /// In it, this message translates to:
  /// **'Elimina e unisciti'**
  String get pairingDiscardAndJoin;

  /// No description provided for @pairingLeaveAndJoin.
  ///
  /// In it, this message translates to:
  /// **'Lascia e unisciti'**
  String get pairingLeaveAndJoin;

  /// Title of the join screen shown to a device with no household when the owner has closed household creation (migration 00034).
  ///
  /// In it, this message translates to:
  /// **'Unisciti alla famiglia'**
  String get joinGateTitle;

  /// Body of the join screen. The path names the Settings entries as they appear on screen (settingsTitle → pairingTitle → pairingGenerate).
  ///
  /// In it, this message translates to:
  /// **'Questa app è già configurata per una famiglia. Inserisci il codice o scansiona il QR da un dispositivo già attivo per unirti.\n\nSul dispositivo già attivo: Impostazioni → Abbina un dispositivo → Genera codice.'**
  String get joinGateMessage;

  /// No description provided for @syncTitle.
  ///
  /// In it, this message translates to:
  /// **'Sincronizzazione'**
  String get syncTitle;

  /// No description provided for @syncUnavailable.
  ///
  /// In it, this message translates to:
  /// **'Sincronizzazione non disponibile.'**
  String get syncUnavailable;

  /// No description provided for @syncConnected.
  ///
  /// In it, this message translates to:
  /// **'Connesso'**
  String get syncConnected;

  /// No description provided for @syncConnecting.
  ///
  /// In it, this message translates to:
  /// **'Connessione in corso…'**
  String get syncConnecting;

  /// No description provided for @syncOffline.
  ///
  /// In it, this message translates to:
  /// **'Offline'**
  String get syncOffline;

  /// No description provided for @syncNever.
  ///
  /// In it, this message translates to:
  /// **'Mai'**
  String get syncNever;

  /// No description provided for @syncSyncedOnce.
  ///
  /// In it, this message translates to:
  /// **'Dati sincronizzati almeno una volta'**
  String get syncSyncedOnce;

  /// No description provided for @syncWaitingFirst.
  ///
  /// In it, this message translates to:
  /// **'In attesa della prima sincronizzazione'**
  String get syncWaitingFirst;

  /// No description provided for @syncLastSync.
  ///
  /// In it, this message translates to:
  /// **'Ultima sincronizzazione'**
  String get syncLastSync;

  /// No description provided for @syncDownload.
  ///
  /// In it, this message translates to:
  /// **'Download'**
  String get syncDownload;

  /// No description provided for @syncUpload.
  ///
  /// In it, this message translates to:
  /// **'Upload'**
  String get syncUpload;

  /// No description provided for @syncInProgress.
  ///
  /// In it, this message translates to:
  /// **'In corso…'**
  String get syncInProgress;

  /// No description provided for @syncIdle.
  ///
  /// In it, this message translates to:
  /// **'Inattivo'**
  String get syncIdle;

  /// No description provided for @syncLastError.
  ///
  /// In it, this message translates to:
  /// **'Ultimo errore'**
  String get syncLastError;

  /// No description provided for @syncDiagnostics.
  ///
  /// In it, this message translates to:
  /// **'Diagnostica reattività'**
  String get syncDiagnostics;

  /// No description provided for @syncOfflineNote.
  ///
  /// In it, this message translates to:
  /// **'L\'app funziona anche offline: le modifiche restano sul dispositivo e si sincronizzano appena torna la rete.'**
  String get syncOfflineNote;

  /// No description provided for @deleteDishTitle.
  ///
  /// In it, this message translates to:
  /// **'Eliminare il piatto?'**
  String get deleteDishTitle;

  /// No description provided for @deleteDishWithPlans.
  ///
  /// In it, this message translates to:
  /// **'Questo piatto è usato in {count, plural, =1{1 cena pianificata} other{{count} cene pianificate}}: eliminandolo verrà rimosso anche da quelle. Eliminare comunque?'**
  String deleteDishWithPlans(int count);

  /// No description provided for @deleteDishNoPlan.
  ///
  /// In it, this message translates to:
  /// **'Il piatto verrà rimosso dal catalogo. Eliminare?'**
  String get deleteDishNoPlan;

  /// No description provided for @unitGrammi.
  ///
  /// In it, this message translates to:
  /// **'Grammi (g)'**
  String get unitGrammi;

  /// No description provided for @unitChilogrammi.
  ///
  /// In it, this message translates to:
  /// **'Chilogrammi (kg)'**
  String get unitChilogrammi;

  /// No description provided for @unitMillilitri.
  ///
  /// In it, this message translates to:
  /// **'Millilitri (ml)'**
  String get unitMillilitri;

  /// No description provided for @unitLitri.
  ///
  /// In it, this message translates to:
  /// **'Litri (l)'**
  String get unitLitri;

  /// No description provided for @unitPezzo.
  ///
  /// In it, this message translates to:
  /// **'Pezzo (pz)'**
  String get unitPezzo;

  /// No description provided for @unitPezzoSymbol.
  ///
  /// In it, this message translates to:
  /// **'pz'**
  String get unitPezzoSymbol;

  /// No description provided for @difficultyFacile.
  ///
  /// In it, this message translates to:
  /// **'Facile'**
  String get difficultyFacile;

  /// No description provided for @difficultyMedio.
  ///
  /// In it, this message translates to:
  /// **'Medio'**
  String get difficultyMedio;

  /// No description provided for @difficultyDifficile.
  ///
  /// In it, this message translates to:
  /// **'Difficile'**
  String get difficultyDifficile;

  /// No description provided for @timeVeloce.
  ///
  /// In it, this message translates to:
  /// **'Veloce'**
  String get timeVeloce;

  /// No description provided for @timeMedio.
  ///
  /// In it, this message translates to:
  /// **'Medio'**
  String get timeMedio;

  /// No description provided for @timeLento.
  ///
  /// In it, this message translates to:
  /// **'Lento'**
  String get timeLento;

  /// No description provided for @departmentOrtofrutta.
  ///
  /// In it, this message translates to:
  /// **'Ortofrutta'**
  String get departmentOrtofrutta;

  /// No description provided for @departmentMacelleria.
  ///
  /// In it, this message translates to:
  /// **'Macelleria'**
  String get departmentMacelleria;

  /// No description provided for @departmentPescheria.
  ///
  /// In it, this message translates to:
  /// **'Pescheria'**
  String get departmentPescheria;

  /// No description provided for @departmentSalumi.
  ///
  /// In it, this message translates to:
  /// **'Salumi e formaggi'**
  String get departmentSalumi;

  /// No description provided for @departmentLatticini.
  ///
  /// In it, this message translates to:
  /// **'Latticini e uova'**
  String get departmentLatticini;

  /// No description provided for @departmentPaneForno.
  ///
  /// In it, this message translates to:
  /// **'Pane e forno'**
  String get departmentPaneForno;

  /// No description provided for @departmentDispensa.
  ///
  /// In it, this message translates to:
  /// **'Dispensa'**
  String get departmentDispensa;

  /// No description provided for @departmentSurgelati.
  ///
  /// In it, this message translates to:
  /// **'Surgelati'**
  String get departmentSurgelati;

  /// No description provided for @departmentBevande.
  ///
  /// In it, this message translates to:
  /// **'Bevande'**
  String get departmentBevande;

  /// No description provided for @departmentCasaCura.
  ///
  /// In it, this message translates to:
  /// **'Cura della casa'**
  String get departmentCasaCura;

  /// No description provided for @departmentPersonaCura.
  ///
  /// In it, this message translates to:
  /// **'Cura della persona'**
  String get departmentPersonaCura;

  /// No description provided for @departmentAltro.
  ///
  /// In it, this message translates to:
  /// **'Altro'**
  String get departmentAltro;

  /// No description provided for @departmentUnassigned.
  ///
  /// In it, this message translates to:
  /// **'Senza reparto'**
  String get departmentUnassigned;

  /// No description provided for @ingredientsSearchHint.
  ///
  /// In it, this message translates to:
  /// **'Cerca un ingrediente'**
  String get ingredientsSearchHint;

  /// No description provided for @ingredientsNoResults.
  ///
  /// In it, this message translates to:
  /// **'Nessun ingrediente trovato.'**
  String get ingredientsNoResults;

  /// No description provided for @ingredientsResultCount.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 ingrediente} other{{count} ingredienti}}'**
  String ingredientsResultCount(int count);

  /// No description provided for @ingredientsFilterTitle.
  ///
  /// In it, this message translates to:
  /// **'Filtri'**
  String get ingredientsFilterTitle;

  /// No description provided for @ingredientsFilterDepartment.
  ///
  /// In it, this message translates to:
  /// **'Reparto'**
  String get ingredientsFilterDepartment;

  /// No description provided for @ingredientsFilterUnit.
  ///
  /// In it, this message translates to:
  /// **'Unità'**
  String get ingredientsFilterUnit;

  /// No description provided for @ingredientsFilterQb.
  ///
  /// In it, this message translates to:
  /// **'Quanto basta'**
  String get ingredientsFilterQb;

  /// No description provided for @ingredientsFilterQbYes.
  ///
  /// In it, this message translates to:
  /// **'Solo q.b.'**
  String get ingredientsFilterQbYes;

  /// No description provided for @ingredientsFilterQbNo.
  ///
  /// In it, this message translates to:
  /// **'Solo con quantità'**
  String get ingredientsFilterQbNo;

  /// No description provided for @ingredientsFilterUsage.
  ///
  /// In it, this message translates to:
  /// **'Utilizzo'**
  String get ingredientsFilterUsage;

  /// No description provided for @ingredientsFilterUsed.
  ///
  /// In it, this message translates to:
  /// **'Usati in almeno un piatto'**
  String get ingredientsFilterUsed;

  /// No description provided for @ingredientsFilterUnused.
  ///
  /// In it, this message translates to:
  /// **'Non usati'**
  String get ingredientsFilterUnused;

  /// No description provided for @ingredientsFilterReset.
  ///
  /// In it, this message translates to:
  /// **'Azzera filtri'**
  String get ingredientsFilterReset;

  /// No description provided for @ingredientsSortName.
  ///
  /// In it, this message translates to:
  /// **'Nome'**
  String get ingredientsSortName;

  /// No description provided for @ingredientsSortDepartment.
  ///
  /// In it, this message translates to:
  /// **'Reparto'**
  String get ingredientsSortDepartment;

  /// No description provided for @ingredientsSortUsage.
  ///
  /// In it, this message translates to:
  /// **'Utilizzi'**
  String get ingredientsSortUsage;

  /// No description provided for @ingredientsSortAsc.
  ///
  /// In it, this message translates to:
  /// **'A → Z'**
  String get ingredientsSortAsc;

  /// No description provided for @ingredientsSortDesc.
  ///
  /// In it, this message translates to:
  /// **'Z → A'**
  String get ingredientsSortDesc;

  /// No description provided for @ingredientsViewGrouped.
  ///
  /// In it, this message translates to:
  /// **'Per reparto'**
  String get ingredientsViewGrouped;

  /// No description provided for @ingredientsViewFlat.
  ///
  /// In it, this message translates to:
  /// **'Lista piatta'**
  String get ingredientsViewFlat;

  /// No description provided for @ingredientsUsageCountLabel.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =0{non usato} =1{1 piatto} other{{count} piatti}}'**
  String ingredientsUsageCountLabel(int count);

  /// No description provided for @ingredientAlwaysInList.
  ///
  /// In it, this message translates to:
  /// **'Sempre in lista'**
  String get ingredientAlwaysInList;

  /// No description provided for @ingredientAlwaysInListSubtitle.
  ///
  /// In it, this message translates to:
  /// **'Aggiunto automaticamente alla lista della spesa'**
  String get ingredientAlwaysInListSubtitle;

  /// No description provided for @ingredientDefaultQty.
  ///
  /// In it, this message translates to:
  /// **'Quantità predefinita'**
  String get ingredientDefaultQty;

  /// No description provided for @ingredientsFilterRecurring.
  ///
  /// In it, this message translates to:
  /// **'Ricorrenti'**
  String get ingredientsFilterRecurring;

  /// No description provided for @ingredientsFilterRecurringOnly.
  ///
  /// In it, this message translates to:
  /// **'Solo ricorrenti'**
  String get ingredientsFilterRecurringOnly;

  /// No description provided for @ingredientsFilterNonRecurring.
  ///
  /// In it, this message translates to:
  /// **'Non ricorrenti'**
  String get ingredientsFilterNonRecurring;

  /// No description provided for @listResetChecks.
  ///
  /// In it, this message translates to:
  /// **'Reset spesa'**
  String get listResetChecks;

  /// No description provided for @listResetConfirm.
  ///
  /// In it, this message translates to:
  /// **'Vuoi iniziare un nuovo giro di spesa? Le spunte vengono azzerate e i ricorrenti esclusi tornano in lista. Le voci aggiunte a mano già spuntate risultano comprate ed escono dalla lista; quelle da comprare restano. Piano, righe generate e override restano invariati.'**
  String get listResetConfirm;

  /// No description provided for @listResetDone.
  ///
  /// In it, this message translates to:
  /// **'Spesa azzerata.'**
  String get listResetDone;

  /// No description provided for @listExcludeThisWeek.
  ///
  /// In it, this message translates to:
  /// **'Escludi questa settimana'**
  String get listExcludeThisWeek;

  /// No description provided for @listExcludeFromList.
  ///
  /// In it, this message translates to:
  /// **'Escludi dalla lista'**
  String get listExcludeFromList;

  /// No description provided for @listIncludeAgain.
  ///
  /// In it, this message translates to:
  /// **'Includi di nuovo'**
  String get listIncludeAgain;

  /// No description provided for @listRecurringLabel.
  ///
  /// In it, this message translates to:
  /// **'ricorrente'**
  String get listRecurringLabel;

  /// No description provided for @historyTitle.
  ///
  /// In it, this message translates to:
  /// **'Settimane passate'**
  String get historyTitle;

  /// No description provided for @historyEmpty.
  ///
  /// In it, this message translates to:
  /// **'Nessuna settimana passata.'**
  String get historyEmpty;

  /// No description provided for @dishNeverPlanned.
  ///
  /// In it, this message translates to:
  /// **'mai'**
  String get dishNeverPlanned;

  /// No description provided for @dishThisWeek.
  ///
  /// In it, this message translates to:
  /// **'questa settimana'**
  String get dishThisWeek;

  /// No description provided for @dishOneWeekAgo.
  ///
  /// In it, this message translates to:
  /// **'1 settimana fa'**
  String get dishOneWeekAgo;

  /// No description provided for @dishWeeksAgo.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 settimana fa} other{{count} settimane fa}}'**
  String dishWeeksAgo(int count);

  /// No description provided for @dishSortLeastRecent.
  ///
  /// In it, this message translates to:
  /// **'Meno recenti'**
  String get dishSortLeastRecent;

  /// No description provided for @dishFilterNotMadeSince.
  ///
  /// In it, this message translates to:
  /// **'Non fatto da oltre'**
  String get dishFilterNotMadeSince;

  /// No description provided for @dishFilterWeeks.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 settimana} other{{count} settimane}}'**
  String dishFilterWeeks(int count);

  /// No description provided for @dishLastPlannedLabel.
  ///
  /// In it, this message translates to:
  /// **'Da quanto'**
  String get dishLastPlannedLabel;

  /// No description provided for @surpriseMe.
  ///
  /// In it, this message translates to:
  /// **'Sorprendimi'**
  String get surpriseMe;

  /// No description provided for @surpriseMePartial.
  ///
  /// In it, this message translates to:
  /// **'{filled, plural, =1{Riempito 1 giorno} other{Riempiti {filled} giorni}} su {total}. Non ci sono abbastanza piatti disponibili.'**
  String surpriseMePartial(int filled, int total);

  /// No description provided for @surpriseMeRegenerate.
  ///
  /// In it, this message translates to:
  /// **'Rigenera'**
  String get surpriseMeRegenerate;

  /// No description provided for @surpriseMeUndo.
  ///
  /// In it, this message translates to:
  /// **'Annulla'**
  String get surpriseMeUndo;

  /// No description provided for @surpriseMeNoDishes.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto disponibile per i giorni vuoti.'**
  String get surpriseMeNoDishes;

  /// No description provided for @surpriseMeSuccess.
  ///
  /// In it, this message translates to:
  /// **'Piano completato!'**
  String get surpriseMeSuccess;

  /// No description provided for @whatCanIMake.
  ///
  /// In it, this message translates to:
  /// **'Cosa posso fare?'**
  String get whatCanIMake;

  /// No description provided for @whatCanIMakeAddIngredient.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi ingrediente'**
  String get whatCanIMakeAddIngredient;

  /// No description provided for @whatCanIMakePrompt.
  ///
  /// In it, this message translates to:
  /// **'Dimmi cosa hai in casa: ti mostro i piatti che puoi preparare, dai più completi.'**
  String get whatCanIMakePrompt;

  /// No description provided for @whatCanIMakeQbNote.
  ///
  /// In it, this message translates to:
  /// **'Gli ingredienti \"quanto basta\" (sale, olio, spezie…) contano sempre come disponibili.'**
  String get whatCanIMakeQbNote;

  /// No description provided for @whatCanIMakeNoResults.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto usa questi ingredienti.'**
  String get whatCanIMakeNoResults;

  /// No description provided for @whatCanIMakeNoResultsFiltered.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto con questi ingredienti rispetta i filtri attivi.'**
  String get whatCanIMakeNoResultsFiltered;

  /// No description provided for @whatCanIMakeHaveAll.
  ///
  /// In it, this message translates to:
  /// **'Hai tutto'**
  String get whatCanIMakeHaveAll;

  /// No description provided for @whatCanIMakeCoverage.
  ///
  /// In it, this message translates to:
  /// **'{total, plural, =1{{have} di 1 ingrediente} other{{have} di {total} ingredienti}}'**
  String whatCanIMakeCoverage(int have, int total);

  /// No description provided for @whatCanIMakeMissing.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{Manca 1} other{Mancano {count}}}'**
  String whatCanIMakeMissing(int count);

  /// No description provided for @dishDetailOpenRecipe.
  ///
  /// In it, this message translates to:
  /// **'Apri la ricetta originale'**
  String get dishDetailOpenRecipe;

  /// No description provided for @dishDetailPlan.
  ///
  /// In it, this message translates to:
  /// **'Pianifica…'**
  String get dishDetailPlan;

  /// No description provided for @dishDetailNotFound.
  ///
  /// In it, this message translates to:
  /// **'Questo piatto non c\'è più.'**
  String get dishDetailNotFound;

  /// No description provided for @dishDetailOwned.
  ///
  /// In it, this message translates to:
  /// **'Ce l\'hai'**
  String get dishDetailOwned;

  /// No description provided for @favoriteAdd.
  ///
  /// In it, this message translates to:
  /// **'Aggiungi ai preferiti'**
  String get favoriteAdd;

  /// No description provided for @favoriteRemove.
  ///
  /// In it, this message translates to:
  /// **'Togli dai preferiti'**
  String get favoriteRemove;

  /// No description provided for @planSheetTitle.
  ///
  /// In it, this message translates to:
  /// **'Pianifica per…'**
  String get planSheetTitle;

  /// No description provided for @planSheetPrevWeek.
  ///
  /// In it, this message translates to:
  /// **'Settimana precedente'**
  String get planSheetPrevWeek;

  /// No description provided for @planSheetNextWeek.
  ///
  /// In it, this message translates to:
  /// **'Settimana successiva'**
  String get planSheetNextWeek;

  /// No description provided for @planDishDone.
  ///
  /// In it, this message translates to:
  /// **'Pianificato per {day}'**
  String planDishDone(String day);

  /// No description provided for @planDishAlready.
  ///
  /// In it, this message translates to:
  /// **'Già pianificato per {day}'**
  String planDishAlready(String day);

  /// No description provided for @planDishChecked.
  ///
  /// In it, this message translates to:
  /// **'Pianificato per {day} · {count, plural, =1{1 ingrediente che hai già è spuntato} other{{count} ingredienti che hai già sono spuntati}}'**
  String planDishChecked(String day, int count);

  /// No description provided for @planDishKeptShared.
  ///
  /// In it, this message translates to:
  /// **'{count, plural, =1{1 ingrediente che hai resta in lista: serve anche a un\'altra cena} other{{count} ingredienti che hai restano in lista: servono anche ad altre cene}}'**
  String planDishKeptShared(int count);

  /// No description provided for @dishScopeMine.
  ///
  /// In it, this message translates to:
  /// **'Miei'**
  String get dishScopeMine;

  /// No description provided for @dishScopeFavorites.
  ///
  /// In it, this message translates to:
  /// **'Preferiti'**
  String get dishScopeFavorites;

  /// No description provided for @dishScopeAll.
  ///
  /// In it, this message translates to:
  /// **'Tutti'**
  String get dishScopeAll;

  /// No description provided for @dishScopeEmptyMine.
  ///
  /// In it, this message translates to:
  /// **'Nessuno dei tuoi piatti corrisponde.'**
  String get dishScopeEmptyMine;

  /// No description provided for @dishScopeEmptyFavorites.
  ///
  /// In it, this message translates to:
  /// **'Nessun preferito qui. Tocca la stella su un piatto per aggiungerlo.'**
  String get dishScopeEmptyFavorites;

  /// No description provided for @dishScopeShowAll.
  ///
  /// In it, this message translates to:
  /// **'Cerca in tutti'**
  String get dishScopeShowAll;

  /// No description provided for @surpriseScopeTitle.
  ///
  /// In it, this message translates to:
  /// **'Sorprendimi con…'**
  String get surpriseScopeTitle;

  /// No description provided for @surpriseScopeMineDetail.
  ///
  /// In it, this message translates to:
  /// **'I piatti di famiglia, quelli che hai creato e i preferiti'**
  String get surpriseScopeMineDetail;

  /// No description provided for @surpriseScopeFavoritesDetail.
  ///
  /// In it, this message translates to:
  /// **'Solo i piatti con la stella'**
  String get surpriseScopeFavoritesDetail;

  /// No description provided for @surpriseScopeAllDetail.
  ///
  /// In it, this message translates to:
  /// **'Tutto il ricettario, anche le ricette mai provate'**
  String get surpriseScopeAllDetail;

  /// No description provided for @tonightTitle.
  ///
  /// In it, this message translates to:
  /// **'Stasera'**
  String get tonightTitle;

  /// No description provided for @tonightEmpty.
  ///
  /// In it, this message translates to:
  /// **'niente in programma'**
  String get tonightEmpty;

  /// No description provided for @tonightChoose.
  ///
  /// In it, this message translates to:
  /// **'Scegli…'**
  String get tonightChoose;

  /// No description provided for @tonightSurprise.
  ///
  /// In it, this message translates to:
  /// **'Sorprendimi stasera'**
  String get tonightSurprise;

  /// No description provided for @tonightSurpriseNoDishes.
  ///
  /// In it, this message translates to:
  /// **'Nessun piatto disponibile per stasera.'**
  String get tonightSurpriseNoDishes;

  /// No description provided for @tonightSurpriseDone.
  ///
  /// In it, this message translates to:
  /// **'La cena di stasera è scelta.'**
  String get tonightSurpriseDone;

  /// No description provided for @tonightLoadError.
  ///
  /// In it, this message translates to:
  /// **'Impossibile pianificare la cena di stasera.'**
  String get tonightLoadError;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['da', 'en', 'it'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'da':
      return AppLocalizationsDa();
    case 'en':
      return AppLocalizationsEn();
    case 'it':
      return AppLocalizationsIt();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
