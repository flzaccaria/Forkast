// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Danish (`da`).
class AppLocalizationsDa extends AppLocalizations {
  AppLocalizationsDa([String locale = 'da']) : super(locale);

  @override
  String get navDishes => 'Retter';

  @override
  String get navPlan => 'Plan';

  @override
  String get navList => 'Liste';

  @override
  String get navIngredients => 'Ingredienser';

  @override
  String get cancel => 'Annuller';

  @override
  String get save => 'Gem';

  @override
  String get add => 'Tilføj';

  @override
  String get delete => 'Slet';

  @override
  String get close => 'Luk';

  @override
  String get confirm => 'Bekræft';

  @override
  String get name => 'Navn';

  @override
  String get required => 'Påkrævet';

  @override
  String get edit => 'Rediger';

  @override
  String get qb => 'efter smag';

  @override
  String get quantoBasta => 'efter smag';

  @override
  String get bootstrapMissingConfig =>
      'Manglende konfiguration. Start med --dart-define for SUPABASE_URL, SUPABASE_ANON_KEY og POWERSYNC_URL.';

  @override
  String get bootstrapError => 'Opstartsfejl';

  @override
  String get bootstrapErrorGeneric =>
      'Der opstod en uventet fejl ved opstart. Tjek din forbindelse, og genstart appen.';

  @override
  String get bootstrapCaptchaFailed =>
      'Robottjekket mislykkedes eller udløb. Tag det igen for at fortsætte.';

  @override
  String get bootstrapCaptchaRetry => 'Tag tjekket igen';

  @override
  String get settingsTitle => 'Indstillinger';

  @override
  String get settingsPlanning => 'Planlægning';

  @override
  String get settingsDefaultGuests => 'Standardantal gæster';

  @override
  String get settingsDefaultGuestsSubtitle => 'Startværdi for hver ny middag';

  @override
  String get settingsWeekStart => 'Ugen starter';

  @override
  String get settingsCatalogs => 'Kataloger';

  @override
  String get settingsCoursesVocabulary => 'Retterordforråd';

  @override
  String get settingsDevices => 'Enheder';

  @override
  String get settingsPairDevice => 'Par en enhed';

  @override
  String get settingsPairDeviceSubtitle => 'Del data med en anden telefon';

  @override
  String get settingsSync => 'Synkronisering';

  @override
  String get settingsSyncSubtitle => 'Synkroniseringsstatus mellem enheder';

  @override
  String get settingsMaintenance => 'Vedligeholdelse';

  @override
  String get settingsBuildVersion => 'Buildversion';

  @override
  String get settingsBuildUpToDate => 'Du har allerede den nyeste version';

  @override
  String get settingsBuildUpdating => 'Ny version fundet: opdaterer…';

  @override
  String get settingsBuildCheckFailed =>
      'Kontrol mislykkedes: prøv igen, når du er online';

  @override
  String get settingsUpdateApp => 'Opdater appen';

  @override
  String get settingsUpdateAppSubtitle =>
      'Hent den nyeste version og genindlæs';

  @override
  String get settingsUpdateAppConfirm =>
      'Appen genindlæses for at hente den nyeste udgivne version. Dine data bliver, hvor de er.';

  @override
  String get settingsReimportRecipes => 'Kør opskriftsimport igen';

  @override
  String get settingsReimportRecipesSubtitle =>
      'Tilføjer de medfølgende opskrifter, der mangler';

  @override
  String get settingsReimportRunning => 'Importerer…';

  @override
  String get settingsReimportNothing =>
      'Ingen nye opskrifter: de er alle i kataloget i forvejen.';

  @override
  String get settingsReimportNoBatch =>
      'Denne build indeholder ingen opskriftspakke: der er intet at importere.';

  @override
  String get settingsReimportError =>
      'Import mislykkedes. Se konsollen for detaljer.';

  @override
  String settingsReimportDone(int created, int skipped) {
    String _temp0 = intl.Intl.pluralLogic(
      created,
      locale: localeName,
      other: '$created opskrifter tilføjet',
      one: '1 opskrift tilføjet',
    );
    return '$_temp0, $skipped fandtes allerede.';
  }

  @override
  String get settingsLanguage => 'Sprog';

  @override
  String get settingsLanguageSubtitle => 'Brugerfladesprog';

  @override
  String get languageSystem => 'System';

  @override
  String get languageIt => 'Italiano';

  @override
  String get languageEn => 'English';

  @override
  String get languageDa => 'Dansk';

  @override
  String get dishesSearchHint => 'Søg efter en ret';

  @override
  String get dishesEmptyState =>
      'Ingen retter endnu.\nTryk + for at oprette den første.';

  @override
  String get dishesNoResults => 'Ingen retter fundet.';

  @override
  String get filterAll => 'Alle';

  @override
  String get dishesFilterTitle => 'Filtre';

  @override
  String get dishesFilterReset => 'Nulstil filtre';

  @override
  String dishesResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count retter',
      one: '1 ret',
    );
    return '$_temp0';
  }

  @override
  String get dishesSortLabel => 'Sortér efter';

  @override
  String get dishEditorNewTitle => 'Ny ret';

  @override
  String get dishEditorEditTitle => 'Rediger ret';

  @override
  String get dishEditorNameLabel => 'Navn på ret';

  @override
  String get dishEditorRecipeUrl => 'Opskriftslink';

  @override
  String get dishEditorRecipeSource => 'Kilde';

  @override
  String get dishEditorRecipeSourceHelper =>
      'Hvor opskriften kommer fra (side eller samling)';

  @override
  String get dishEditorInvalidRecipeUrl =>
      'Ugyldigt link: brug en http(s)-adresse.';

  @override
  String get dishEditorNameRequired => 'Indtast retnavnet';

  @override
  String dishEditorInvalidQty(String name) {
    return 'Ugyldig mængde for $name';
  }

  @override
  String get dishEditorSaveError => 'Fejl ved gemning af ret';

  @override
  String get dishEditorDeleteError => 'Fejl ved sletning af ret';

  @override
  String get dishEditorDifficulty => 'Sværhedsgrad';

  @override
  String get dishEditorTime => 'Tid';

  @override
  String get dishEditorIngredients => 'Ingredienser';

  @override
  String get dishEditorQuantitiesNote => 'Mængder er for 4 personer';

  @override
  String get dishEditorNoIngredients => 'Ingen ingredienser tilføjet.';

  @override
  String get dishEditorCourse => 'Ret';

  @override
  String get dishEditorNoCoursesDefined =>
      'Ingen retter defineret. Tilføj dem i Indstillinger → Retterordforråd.';

  @override
  String get dishEditorCreateIngredient => 'Opret ny ingrediens';

  @override
  String get dishEditorSimilarExisting => 'Lignende ingredienser findes';

  @override
  String get dishEditorSimilarExistingMessage =>
      'Lignende ingredienser findes allerede i kataloget:';

  @override
  String get dishEditorCreateAnyway => 'Opret alligevel';

  @override
  String get dishEditorCatalogEmpty =>
      'Kataloget er tomt. Opret den første ingrediens.';

  @override
  String get planPrevWeekEmpty => 'Den forrige uge er tom.';

  @override
  String get planWeekNotEmpty => 'Denne uge er ikke tom';

  @override
  String get planWeekNotEmptyMessage =>
      'Vil du erstatte de eksisterende retter eller tilføje dem fra den forrige uge?';

  @override
  String get planMerge => 'Tilføj';

  @override
  String get planReplace => 'Erstat';

  @override
  String get planWeekCopied => 'Uge kopieret.';

  @override
  String get planCopyPrevWeek => 'Kopiér forrige uge';

  @override
  String get planNoDishes => 'Ingen retter';

  @override
  String planGuests(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count gæster',
      one: '1 gæst',
    );
    return '$_temp0';
  }

  @override
  String planWeekLabel(int week, int year) {
    return 'Uge $week · $year';
  }

  @override
  String get planToday => 'I dag';

  @override
  String get dayGuests => 'Gæster';

  @override
  String get dayAddDish => 'Tilføj ret';

  @override
  String get dayEmptyState =>
      'Ingen retter til denne middag.\nTryk \"Tilføj ret\" for at starte.';

  @override
  String get listGenerateError => 'Fejl ved generering af listen';

  @override
  String get dayLoadError => 'Kunne ikke åbne denne middag.';

  @override
  String get retry => 'Prøv igen';

  @override
  String get pickerTitle => 'Tilføj retter';

  @override
  String pickerAddCount(int count) {
    return 'Tilføj ($count)';
  }

  @override
  String get pickerEmptyCatalog => 'Ingen retter i kataloget.';

  @override
  String get pickerAlreadyInDinner => 'Allerede i denne middag';

  @override
  String get listThisWeek => 'Denne uge';

  @override
  String get listNextWeek => 'Næste uge';

  @override
  String get listEmpty =>
      'Intet på listen endnu.\nPlanlæg nogle middage, så klarer jeg resten.';

  @override
  String get listGeneratedEmpty =>
      'Det genererede lag er tomt: denne uges plan har ingen retter med ingredienser.';

  @override
  String get listModified => 'ændret';

  @override
  String get listRemoved => 'fjernet';

  @override
  String get listManualAdds => 'MANUELLE TILFØJELSER';

  @override
  String get listManualBadge => 'manuel';

  @override
  String get listEditQty => 'Rediger mængde';

  @override
  String get listRemoveFromList => 'Fjern fra listen';

  @override
  String get listRestoreCalculated => 'Gendan beregnet værdi';

  @override
  String listQtyDialogTitle(String name) {
    return 'Mængde — $name';
  }

  @override
  String get listManualTitle => 'Manuel post';

  @override
  String get listQtyLabel => 'Mængde (valgfrit)';

  @override
  String get listUnitLabel => 'Enhed (valgf.)';

  @override
  String get listManualAdd => 'Tilføj';

  @override
  String get listShowChecked => 'Vis afkrydsede';

  @override
  String get listHideChecked => 'Skjul afkrydsede';

  @override
  String listCheckedSnack(String name) {
    return '✓ $name';
  }

  @override
  String get listUndoCheck => 'Fortryd';

  @override
  String get listHistoryTitle => 'Listehistorik';

  @override
  String get listHistoryEmpty => 'Ingen ændringer til listen endnu.';

  @override
  String get listHistoryAdded => 'Tilføjet';

  @override
  String get listHistoryRemoved => 'Fjernet';

  @override
  String get tagsTitle => 'Retterordforråd';

  @override
  String get tagsCourses => 'Retter';

  @override
  String get tagsNewCourse => 'Ny ret';

  @override
  String get tagsRename => 'Omdøb';

  @override
  String tagsInUse(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count retter',
      one: '1 ret',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'disse retter',
      one: 'denne ret',
    );
    return '\"$name\" bruges i $_temp0: fjern den fra $_temp1 først.';
  }

  @override
  String get tagsEmptyHint =>
      'Ingen retter. Eksempler: Forret, Hovedret, Tilbehør.';

  @override
  String get ingredientFormNewTitle => 'Ny ingrediens';

  @override
  String get ingredientFormEditTitle => 'Rediger ingrediens';

  @override
  String get ingredientFormUnitLabel => 'Måleenhed';

  @override
  String get ingredientFormUnitLocked =>
      'Låst: ingrediensen bruges allerede i en ret';

  @override
  String get ingredientFormQb => 'Efter smag';

  @override
  String get ingredientFormQbSubtitle => 'Ingen mængde, ikke skaleret';

  @override
  String get ingredientFormDepartment => 'Afdeling';

  @override
  String get ingredientFormDepartmentHelper =>
      'Grupperer indkøbslisten efter afdeling';

  @override
  String get ingredientFormDuplicateError =>
      'Fejl: en ingrediens med dette navn findes allerede?';

  @override
  String get ingredientsAdded => 'Ingrediens tilføjet';

  @override
  String get ingredientsEmptyState =>
      'Ingen ingredienser endnu.\nTryk + for at tilføje den første.';

  @override
  String ingredientsUsageTitle(String name) {
    return '\"$name\" — hvor den bruges';
  }

  @override
  String get ingredientsNotUsed => 'Bruges ikke i nogen ret.';

  @override
  String ingredientsUsedInCount(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count retter',
      one: '1 ret',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'disse retter',
      one: 'denne ret',
    );
    return '\"$name\" bruges i $_temp0: fjern den fra $_temp1 først.';
  }

  @override
  String ingredientsDeleted(String name) {
    return '\"$name\" slettet.';
  }

  @override
  String get ingredientsNoMergeCandidates =>
      'Ingen ingrediens med samme enhed at flette.';

  @override
  String ingredientsMergeTitle(String name) {
    return 'Flet \"$name\" ind i…';
  }

  @override
  String ingredientsMergeSuccess(String source, String target) {
    return '\"$source\" flettet ind i \"$target\".';
  }

  @override
  String get ingredientsMergeError =>
      'Fletning mislykkedes: enheder skal matche.';

  @override
  String get ingredientsUsage => 'Hvor den bruges';

  @override
  String get ingredientsMergeDuplicate => 'Flet dublet';

  @override
  String get pairingTitle => 'Par en enhed';

  @override
  String get pairingShowCode => 'Vis kode';

  @override
  String get pairingEnterCode => 'Indtast kode';

  @override
  String get pairingShowCodeInstructions =>
      'Generer en kode og scan den med den anden telefon, eller indtast den manuelt.';

  @override
  String pairingExpiresIn(String time) {
    return 'Udløber om $time';
  }

  @override
  String get pairingGenerateError => 'Kan ikke generere koden.';

  @override
  String get pairingGenerate => 'Generer kode';

  @override
  String get pairingGenerateNew => 'Generer ny kode';

  @override
  String get pairingEnterCodeInstructions =>
      'Indtast koden vist på den anden telefon.';

  @override
  String get pairingSuccess => 'Enhed parret. Synkroniserer…';

  @override
  String get pairingError => 'Parring mislykkedes.';

  @override
  String get pairingJoin => 'Tilslut';

  @override
  String get pairingHasDataTitle => 'Denne telefon har allerede data';

  @override
  String pairingHasDataDishes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count retter oprettet manuelt',
      one: '1 ret oprettet manuelt',
    );
    return '$_temp0';
  }

  @override
  String pairingHasDataDinners(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count planlagte middage',
      one: '1 planlagt middag',
    );
    return '$_temp0';
  }

  @override
  String get pairingHasDataDiscard =>
      'Hvis du tilslutter dig den anden telefon, bliver denne telefons data slettet permanent, og du ser i stedet den anden telefons data.';

  @override
  String pairingHasDataShared(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Disse data bliver ikke slettet: de bliver på de $count andre enheder, der deler dem, men du kan ikke længere se dem på denne telefon.',
      one:
          'Disse data bliver ikke slettet: de bliver på den anden enhed, der deler dem, men du kan ikke længere se dem på denne telefon.',
    );
    return '$_temp0';
  }

  @override
  String get pairingHasDataWrongPhone =>
      'Hvis det er disse data, du vil beholde, så annuller og gør det omvendt: generer koden på denne telefon og indtast den på den anden.';

  @override
  String get pairingDiscardAndJoin => 'Slet og tilslut';

  @override
  String get pairingLeaveAndJoin => 'Forlad og tilslut';

  @override
  String get joinGateTitle => 'Tilslut familien';

  @override
  String get joinGateMessage =>
      'Denne app er allerede sat op til en familie. Indtast koden eller scan QR-koden fra en enhed, der allerede er med, for at tilslutte dig.\n\nPå den enhed: Indstillinger → Par en enhed → Generer kode.';

  @override
  String get syncTitle => 'Synkronisering';

  @override
  String get syncUnavailable => 'Synkronisering ikke tilgængelig.';

  @override
  String get syncConnected => 'Forbundet';

  @override
  String get syncConnecting => 'Forbinder…';

  @override
  String get syncOffline => 'Offline';

  @override
  String get syncNever => 'Aldrig';

  @override
  String get syncSyncedOnce => 'Data synkroniseret mindst én gang';

  @override
  String get syncWaitingFirst => 'Venter på første synkronisering';

  @override
  String get syncLastSync => 'Sidste synkronisering';

  @override
  String get syncDownload => 'Download';

  @override
  String get syncUpload => 'Upload';

  @override
  String get syncInProgress => 'I gang…';

  @override
  String get syncIdle => 'Inaktiv';

  @override
  String get syncLastError => 'Sidste fejl';

  @override
  String get syncDiagnostics => 'Reaktivitetsdiagnostik';

  @override
  String get syncOfflineNote =>
      'Appen virker også offline: ændringer forbliver på enheden og synkroniseres, når netværket er tilbage.';

  @override
  String get deleteDishTitle => 'Slet denne ret?';

  @override
  String deleteDishWithPlans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count planlagte middage',
      one: '1 planlagt middag',
    );
    return 'Denne ret bruges i $_temp0: sletning fjerner den også derfra. Slet alligevel?';
  }

  @override
  String get deleteDishNoPlan => 'Retten fjernes fra kataloget. Slet?';

  @override
  String get unitGrammi => 'Gram (g)';

  @override
  String get unitChilogrammi => 'Kilogram (kg)';

  @override
  String get unitMillilitri => 'Milliliter (ml)';

  @override
  String get unitLitri => 'Liter (l)';

  @override
  String get unitPezzo => 'Styk (stk)';

  @override
  String get unitPezzoSymbol => 'stk';

  @override
  String get difficultyFacile => 'Let';

  @override
  String get difficultyMedio => 'Middel';

  @override
  String get difficultyDifficile => 'Svær';

  @override
  String get timeVeloce => 'Hurtig';

  @override
  String get timeMedio => 'Middel';

  @override
  String get timeLento => 'Langsom';

  @override
  String get departmentOrtofrutta => 'Frugt og grønt';

  @override
  String get departmentMacelleria => 'Slagter';

  @override
  String get departmentPescheria => 'Fiskehandler';

  @override
  String get departmentSalumi => 'Pålæg og ost';

  @override
  String get departmentLatticini => 'Mejeri og æg';

  @override
  String get departmentPaneForno => 'Brød og bageri';

  @override
  String get departmentDispensa => 'Spisekammer';

  @override
  String get departmentSurgelati => 'Frost';

  @override
  String get departmentBevande => 'Drikkevarer';

  @override
  String get departmentCasaCura => 'Husholdning';

  @override
  String get departmentPersonaCura => 'Personlig pleje';

  @override
  String get departmentAltro => 'Andet';

  @override
  String get departmentUnassigned => 'Ingen afdeling';

  @override
  String get ingredientsSearchHint => 'Søg efter en ingrediens';

  @override
  String get ingredientsNoResults => 'Ingen ingredienser fundet.';

  @override
  String ingredientsResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ingredienser',
      one: '1 ingrediens',
    );
    return '$_temp0';
  }

  @override
  String get ingredientsFilterTitle => 'Filtre';

  @override
  String get ingredientsFilterDepartment => 'Afdeling';

  @override
  String get ingredientsFilterUnit => 'Enhed';

  @override
  String get ingredientsFilterQb => 'Efter smag';

  @override
  String get ingredientsFilterQbYes => 'Kun efter smag';

  @override
  String get ingredientsFilterQbNo => 'Kun med mængde';

  @override
  String get ingredientsFilterUsage => 'Brug';

  @override
  String get ingredientsFilterUsed => 'Bruges i mindst én ret';

  @override
  String get ingredientsFilterUnused => 'Ikke brugt';

  @override
  String get ingredientsFilterReset => 'Nulstil filtre';

  @override
  String get ingredientsSortName => 'Navn';

  @override
  String get ingredientsSortDepartment => 'Afdeling';

  @override
  String get ingredientsSortUsage => 'Antal brug';

  @override
  String get ingredientsSortAsc => 'A → Z';

  @override
  String get ingredientsSortDesc => 'Z → A';

  @override
  String get ingredientsViewGrouped => 'Efter afdeling';

  @override
  String get ingredientsViewFlat => 'Flad liste';

  @override
  String ingredientsUsageCountLabel(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count retter',
      one: '1 ret',
      zero: 'ikke brugt',
    );
    return '$_temp0';
  }

  @override
  String get ingredientAlwaysInList => 'Altid på listen';

  @override
  String get ingredientAlwaysInListSubtitle =>
      'Tilføjes automatisk til indkøbslisten';

  @override
  String get ingredientDefaultQty => 'Standardmængde';

  @override
  String get ingredientsFilterRecurring => 'Tilbagevendende';

  @override
  String get ingredientsFilterRecurringOnly => 'Kun tilbagevendende';

  @override
  String get ingredientsFilterNonRecurring => 'Ikke tilbagevendende';

  @override
  String get listResetChecks => 'Nulstil indkøb';

  @override
  String get listResetConfirm =>
      'Vil du starte en ny indkøbsrunde? Flueben nulstilles, og ekskluderede faste varer kommer tilbage. Manuelt tilføjede varer med flueben regnes som købt og forsvinder fra listen; dem, der stadig skal købes, bliver. Plan, genererede rækker og tilpasninger forbliver uændrede.';

  @override
  String get listResetDone => 'Indkøb nulstillet.';

  @override
  String get listExcludeThisWeek => 'Ekskluder denne uge';

  @override
  String get listExcludeFromList => 'Ekskluder fra listen';

  @override
  String get listIncludeAgain => 'Inkluder igen';

  @override
  String get listRecurringLabel => 'tilbagevendende';

  @override
  String get historyTitle => 'Tidligere uger';

  @override
  String get historyEmpty => 'Ingen tidligere uger.';

  @override
  String get dishNeverPlanned => 'aldrig';

  @override
  String get dishThisWeek => 'denne uge';

  @override
  String get dishOneWeekAgo => '1 uge siden';

  @override
  String dishWeeksAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count uger siden',
      one: '1 uge siden',
    );
    return '$_temp0';
  }

  @override
  String get dishSortLeastRecent => 'Mindst nylige';

  @override
  String get dishFilterNotMadeSince => 'Ikke lavet i over';

  @override
  String dishFilterWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count uger',
      one: '1 uge',
    );
    return '$_temp0';
  }

  @override
  String get dishLastPlannedLabel => 'Sidst lavet';

  @override
  String get surpriseMe => 'Overrask mig';

  @override
  String surpriseMePartial(int filled, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      filled,
      locale: localeName,
      other: 'Fyldt $filled dage',
      one: 'Fyldt 1 dag',
    );
    return '$_temp0 af $total. Ikke nok retter tilgængelige.';
  }

  @override
  String get surpriseMeRegenerate => 'Regenerer';

  @override
  String get surpriseMeUndo => 'Fortryd';

  @override
  String get surpriseMeNoDishes =>
      'Ingen retter tilgængelige til de tomme dage.';

  @override
  String get surpriseMeSuccess => 'Plan fuldført!';

  @override
  String get whatCanIMake => 'Hvad kan jeg lave?';

  @override
  String get whatCanIMakeAddIngredient => 'Tilføj ingrediens';

  @override
  String get whatCanIMakePrompt =>
      'Fortæl mig, hvad du har derhjemme, så viser jeg dig de retter, du kan lave – de mest komplette først.';

  @override
  String get whatCanIMakeQbNote =>
      'Ingredienser \"efter smag\" (salt, olie, krydderier …) tæller altid som tilgængelige.';

  @override
  String get whatCanIMakeNoResults => 'Ingen retter bruger disse ingredienser.';

  @override
  String get whatCanIMakeNoResultsFiltered =>
      'Ingen retter med disse ingredienser matcher de aktive filtre.';

  @override
  String get whatCanIMakeHaveAll => 'Du har det hele';

  @override
  String whatCanIMakeCoverage(int have, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$have af $total ingredienser',
      one: '$have af 1 ingrediens',
    );
    return '$_temp0';
  }

  @override
  String whatCanIMakeMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Mangler $count',
      one: 'Mangler 1',
    );
    return '$_temp0';
  }

  @override
  String get dishDetailOpenRecipe => 'Åbn den originale opskrift';

  @override
  String get dishDetailPlan => 'Planlæg…';

  @override
  String get dishDetailNotFound => 'Denne ret findes ikke længere.';

  @override
  String get dishDetailOwned => 'Du har den';

  @override
  String get favoriteAdd => 'Tilføj til favoritter';

  @override
  String get favoriteRemove => 'Fjern fra favoritter';

  @override
  String get planSheetTitle => 'Planlæg til…';

  @override
  String get planSheetPrevWeek => 'Forrige uge';

  @override
  String get planSheetNextWeek => 'Næste uge';

  @override
  String planDishDone(String day) {
    return 'Planlagt til $day';
  }

  @override
  String planDishAlready(String day) {
    return 'Allerede planlagt til $day';
  }

  @override
  String planDishChecked(String day, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ingredienser, du har, er krydset af',
      one: '1 ingrediens, du har, er krydset af',
    );
    return 'Planlagt til $day · $_temp0';
  }

  @override
  String planDishKeptShared(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count ingredienser, du har, bliver på listen: andre middage skal også bruge dem',
      one:
          '1 ingrediens, du har, bliver på listen: en anden middag skal også bruge den',
    );
    return '$_temp0';
  }

  @override
  String get dishScopeMine => 'Mine';

  @override
  String get dishScopeFavorites => 'Favoritter';

  @override
  String get dishScopeAll => 'Alle';

  @override
  String get dishScopeEmptyMine => 'Ingen af dine retter passer.';

  @override
  String get dishScopeEmptyFavorites =>
      'Ingen favoritter her. Tryk på stjernen ved en ret for at tilføje den.';

  @override
  String get dishScopeShowAll => 'Søg i alle';

  @override
  String get surpriseScopeTitle => 'Overrask mig med…';

  @override
  String get surpriseScopeMineDetail =>
      'Familiens retter, dem du har oprettet, og dine favoritter';

  @override
  String get surpriseScopeFavoritesDetail => 'Kun retter med stjerne';

  @override
  String get surpriseScopeAllDetail =>
      'Hele opskriftsamlingen, også opskrifter I aldrig har prøvet';

  @override
  String get tonightTitle => 'I aften';

  @override
  String get tonightEmpty => 'intet planlagt';

  @override
  String get tonightChoose => 'Vælg…';

  @override
  String get tonightSurprise => 'Overrask mig i aften';

  @override
  String get tonightSurpriseNoDishes =>
      'Ingen retter tilgængelige til i aften.';

  @override
  String get tonightSurpriseDone => 'Aftensmaden er valgt.';

  @override
  String get tonightLoadError => 'Kunne ikke planlægge aftensmaden.';
}
