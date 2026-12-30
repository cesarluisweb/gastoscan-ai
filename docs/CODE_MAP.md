# Mapa de Código (generado)

> Archivo generado por `node scripts/gen_code_map.js`. No lo edites a mano.
> Regenerar tras tocar `lib/` o `test/`: `node scripts/gen_code_map.js`.
> El hook de pre-commit lo actualiza y lo añade al commit.

## Resumen

| Capa | Archivos | Líneas |
|---|---|---|
| `core/` | 8 | 1014 |
| `data/` | 20 | 8379 |
| `domain/` | 23 | 8735 |
| `providers/` | 7 | 3594 |
| `services/` | 30 | 13269 |
| `ui/` | 48 | 41836 |
| `(raiz)/` | 2 | 137 |
| **Total** | **138** | **76964** |

## core/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/core/constants/app_colors.dart` | 69 | `AppColors` | `app_colors_budget_progress_test.dart`, `chat_screen_test.dart`, `dashboard_category_budget_test.dart`, +13 |
| `lib/core/constants/app_constants.dart` | 298 | `AppConstants` | `categoria_model_test.dart`, `gasto_provider_rate_cache_test.dart`, `settings_provider_notifications_test.dart`, +14 |
| `lib/core/theme/app_theme.dart` | 168 | `AppTheme` | - |
| `lib/core/utils/amount_parser.dart` | 98 | - | `amount_parser_test.dart` |
| `lib/core/utils/currency_formatter.dart` | 210 | `CurrencyFormatter` | `analysis_drilldown_screen_test.dart`, `analysis_screen_redesign_test.dart`, `dashboard_category_budget_test.dart`, +4 |
| `lib/core/utils/date_formatter.dart` | 35 | `DateFormatter` | `analysis_screen_redesign_test.dart`, `app_bar_month_selector_test.dart`, `smart_empty_state_and_lifecycle_test.dart` |
| `lib/core/utils/image_hash_service.dart` | 123 | `ImageHashService` | `image_hash_service_test.dart` |
| `lib/core/utils/uuid_generator.dart` | 13 | `UuidGenerator` | `uuid_generator_test.dart` |

## data/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/data/datasources/local/database_helper.dart` | 4405 | `UnitPriceRef`, `PriceHistory`, `DatabaseHelper` | `database_helper_batch_and_async_test.dart`, `database_helper_category_test.dart`, `database_helper_fts_test.dart`, +48 |
| `lib/data/datasources/remote/commitments_remote_data_source.dart` | 19 | `RemoteCommitmentDoc`, `CommitmentsRemoteDataSource` | - |
| `lib/data/datasources/remote/firestore_commitments_remote_data_source.dart` | 56 | `FirestoreCommitmentsRemoteDataSource` | - |
| `lib/data/datasources/remote/firestore_gastos_remote_data_source.dart` | 74 | `FirestoreGastosRemoteDataSource` | - |
| `lib/data/datasources/remote/firestore_habitos_remote_data_source.dart` | 50 | `FirestoreHabitosRemoteDataSource` | - |
| `lib/data/datasources/remote/gastos_remote_data_source.dart` | 26 | `RemoteGasto`, `RemotePresupuesto`, `GastosRemoteDataSource` | `reparar_tasas_dry_run_test.dart`, `sync_habitos_test.dart`, `sync_marcar_synced_sqlite_test.dart`, +1 |
| `lib/data/datasources/remote/gemini_service.dart` | 866 | `VoiceOfflineException`, `VoiceServiceException`, `GeminiService` | `database_helper_batch_and_async_test.dart`, `scan_queue_auto_open_test.dart`, `chat_screen_test.dart`, +5 |
| `lib/data/datasources/remote/habitos_remote_data_source.dart` | 22 | `RemoteHabitoDoc`, `HabitosRemoteDataSource` | `sync_habitos_test.dart` |
| `lib/data/models/categoria_model.dart` | 69 | `CategoriaModel`, `CategoryModel` | `database_helper_category_test.dart`, `categoria_model_test.dart` |
| `lib/data/models/firestore_parse_utils.dart` | 150 | `FirestoreParseUtils` | - |
| `lib/data/models/gasto_firestore_mapper.dart` | 162 | `GastoFirestoreMapper` | `gasto_firestore_mapper_test.dart` |
| `lib/data/models/gasto_model.dart` | 215 | `GastoModel` | `database_helper_batch_and_async_test.dart`, `database_helper_in_memory_harness_test.dart`, `database_helper_migration_v21_test.dart`, +49 |
| `lib/data/models/gemini_extraction_result.dart` | 1070 | `IvaModo`, `TipoLineaExtraccion`, `GeminiExtractionResult` | `fiscal_reconciliation_helper_test.dart`, `gemini_extraction_result_test.dart`, `scan_queue_auto_open_test.dart`, +7 |
| `lib/data/models/item_gasto_model.dart` | 292 | `OrigenCategoria`, `OrigenAlicuota`, `ItemGastoModel` | `backup_sqlite_roundtrip_test.dart`, `database_helper_frequent_commerces_test.dart`, `database_helper_in_memory_harness_test.dart`, +32 |
| `lib/data/models/presupuesto_remoto_model.dart` | 78 | `PresupuestoRemotoModel` | `presupuesto_remoto_model_test.dart`, `sync_orchestration_test.dart` |
| `lib/data/models/shopping_item_model.dart` | 53 | `ShoppingItemModel` | `shopping_item_model_test.dart`, `scan_queue_auto_open_test.dart`, `scan_queue_provider_test.dart`, +6 |
| `lib/data/repositories/commitments_repository.dart` | 206 | `CommitmentsRepository` | `database_helper_migration_v21_test.dart` |
| `lib/data/repositories/gasto_repository.dart` | 329 | `GastoRepository` | `database_helper_batch_and_async_test.dart`, `database_helper_frequent_commerces_test.dart`, `periodo_observado_test.dart`, +16 |
| `lib/data/repositories/habito_repository.dart` | 202 | `HabitoRepository` | `database_helper_migration_v20_test.dart`, `habitos_provider_test.dart`, `sync_habitos_test.dart`, +2 |
| `lib/data/repositories/shopping_list_repository.dart` | 35 | `ShoppingListRepository` | `shopping_list_provider_test.dart`, `more_screen_test.dart`, `shopping_list_screen_test.dart`, +1 |

## domain/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/domain/backup/backup_format.dart` | 1082 | `BackupLimits`, `BackupFormatException`, `BackupManifest`, `BackupItemGasto`, +7 | `backup_sqlite_roundtrip_test.dart`, `database_helper_radar_observations_test.dart`, `backup_format_test.dart`, +2 |
| `lib/domain/backup/backup_restore_plan.dart` | 233 | `BackupLocalState`, `BackupRestorePlan`, `BackupRestoreResult` | `backup_restore_screen_test.dart`, `backup_zip_service_test.dart` |
| `lib/domain/backup/csv_import_models.dart` | 270 | `CsvImportSourceType`, `CsvDateOrder`, `CsvRowStatus`, `CsvColumnMapping`, +6 | `csv_import_parser_and_rates_test.dart`, `csv_import_screen_test.dart` |
| `lib/domain/backup/csv_import_parser.dart` | 763 | `CsvImportParser` | `csv_import_parser_and_rates_test.dart`, `csv_import_service_test.dart` |
| `lib/domain/backup/historical_rate_book.dart` | 302 | `ManualDateRates`, `DateRatesResolution`, `HistoricalRateBook` | `csv_import_parser_and_rates_test.dart`, `csv_import_screen_test.dart`, `csv_import_service_test.dart` |
| `lib/domain/commitments/commitment_models.dart` | 797 | `FrecuenciaCompromiso`, `EstadoOcurrencia`, `OrigenCompromiso`, `CommitmentValidation`, +5 | `database_helper_migration_v21_test.dart`, `recurrence_engine_test.dart`, `commitments_ui_test.dart` |
| `lib/domain/commitments/recurrence_engine.dart` | 469 | `RecurrenceEngine` | `recurrence_engine_test.dart` |
| `lib/domain/diagnostics/rm03_copy_strategy.dart` | 108 | `Rm03DiagnosticIoException`, `Rm03CopyStrategy`, `FileRm03CopyStrategy` | `rm03_diagnostic_protocol_test.dart` |
| `lib/domain/diagnostics/rm03_diagnostic_protocol.dart` | 710 | `Rm03DiagnosticSecurityException`, `Rm03DiagnosticSchemaException`, `Rm03QueryResult`, `Rm03DiagnosticReport`, +1 | `rm03_diagnostic_protocol_test.dart` |
| `lib/domain/finance/fiscal_reconciliation_helper.dart` | 546 | `SesionFiscalInicial`, `SugerenciaCorreccionFiscal`, `EstadoReconciliacionFiscal`, `FiscalReconciliationHelper` | `fiscal_reconciliation_helper_test.dart` |
| `lib/domain/finance/periodo_observado.dart` | 472 | `EstadoPeriodoObservado`, `PeriodoObservado` | `periodo_observado_test.dart`, `periodo_observado_ui_test.dart` |
| `lib/domain/finance/savings_health_calculator.dart` | 111 | `SavingsHealthCalculator` | `periodo_observado_test.dart`, `savings_health_calculator_test.dart`, `chat_context_etapa0_test.dart`, +1 |
| `lib/domain/finance/savings_health_models.dart` | 52 | `SavingsGoalStatus`, `SavingsHealthSnapshot` | `periodo_observado_test.dart`, `savings_health_calculator_test.dart`, `periodo_observado_ui_test.dart` |
| `lib/domain/habitos/habito_engine.dart` | 260 | `HabitoEngine` | `habito_engine_test.dart` |
| `lib/domain/habitos/habito_models.dart` | 241 | `EstadoDiaHabito`, `HabitoGastoInput`, `HabitoDiaRecord`, `DiaHabitoEvaluado`, +1 | `database_helper_migration_v20_test.dart`, `habito_engine_test.dart`, `habitos_provider_test.dart`, +3 |
| `lib/domain/monetary/expense_tuple.dart` | 347 | `ExpenseTuple`, `TupleFailureCode`, `TupleBuildResult`, `TupleBuildSuccess`, +1 | `recurrence_engine_test.dart`, `build_new_expense_tuple_test.dart` |
| `lib/domain/monetary/metodo_liquidacion.dart` | 12 | `MetodoLiquidacion` | `database_helper_migration_v21_test.dart`, `recurrence_engine_test.dart`, `build_new_expense_tuple_test.dart`, +1 |
| `lib/domain/monetary/monetary_resolution.dart` | 246 | `EstadoValorMonetario`, `EstadoTasaPersistida`, `ValorMonetarioResuelto` | `contenido_negocio_identico_test.dart`, `resolve_persisted_expense_test.dart` |
| `lib/domain/monetary/rate_market.dart` | 85 | `RateMarket`, `EstadoTasaMoneda`, `RateSourceId` | `recurrence_engine_test.dart`, `build_new_expense_tuple_test.dart`, `rate_market_test.dart`, +2 |
| `lib/domain/monetary/rate_quote_input.dart` | 129 | `QuoteValidationError`, `RateQuoteInput` | `recurrence_engine_test.dart`, `build_new_expense_tuple_test.dart`, `rate_quote_input_test.dart` |
| `lib/domain/monetary/resumen_lente_monetario.dart` | 78 | `ResumenLenteMonetario` | `resumen_lente_monetario_test.dart` |
| `lib/domain/radar/price_radar_engine.dart` | 722 | `PriceRadarEngine` | `database_helper_price_radar_test.dart`, `database_helper_radar_observations_test.dart`, `price_radar_engine_test.dart`, +2 |
| `lib/domain/radar/price_radar_models.dart` | 700 | `RadarUnitKind`, `RadarSortMode`, `RadarEntrySource`, `RadarSourceFilter`, +10 | `database_helper_price_radar_test.dart`, `database_helper_radar_observations_test.dart`, `price_radar_engine_test.dart`, +6 |

## providers/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/providers/chat_provider.dart` | 175 | `ChatProvider` | `chat_provider_test.dart`, `chat_screen_test.dart`, `more_screen_test.dart`, +2 |
| `lib/providers/commitments_provider.dart` | 254 | `CommitmentsProvider` | - |
| `lib/providers/gasto_provider.dart` | 1163 | `PresupuestoPropuesto`, `GastoProvider` | `database_helper_batch_and_async_test.dart`, `database_helper_frequent_commerces_test.dart`, `periodo_observado_test.dart`, +37 |
| `lib/providers/habitos_provider.dart` | 290 | `HabitosProvider` | `habitos_provider_test.dart`, `dashboard_day_zero_ux_test.dart`, `habit_streak_card_test.dart` |
| `lib/providers/scan_queue_provider.dart` | 795 | `ScanQueueProvider` | `scan_queue_auto_open_test.dart`, `scan_queue_provider_test.dart`, `analysis_screen_redesign_test.dart`, +26 |
| `lib/providers/settings_provider.dart` | 684 | `SettingsProvider` | `settings_provider_notifications_test.dart`, `settings_provider_rate_cache_test.dart`, `settings_provider_security_test.dart`, +33 |
| `lib/providers/shopping_list_provider.dart` | 233 | `ShoppingListProvider` | `shopping_list_provider_test.dart`, `more_screen_test.dart`, `shopping_list_screen_test.dart`, +1 |

## services/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/services/ai_insight_service.dart` | 1789 | `AiHiddenSignals`, `ParsedDashboardInsight`, `AiDashboardInsight`, `AiInsightService` | `dashboard_screen_test.dart`, `ai_insight_service_test.dart`, `chat_context_etapa0_test.dart`, +4 |
| `lib/services/ai_report_service.dart` | 131 | `AiReportException`, `AiReportService` | `chat_screen_test.dart`, `ai_report_service_test.dart` |
| `lib/services/backup_zip_service.dart` | 867 | `BackupZipLimits`, `BackupExportResult`, `BackupInspectionResult`, `BackupZipService` | `backup_restore_screen_test.dart`, `backup_zip_service_test.dart` |
| `lib/services/category_classifier_service.dart` | 283 | `CategoryClassifierService` | `category_classifier_service_test.dart` |
| `lib/services/chat_context_builder.dart` | 847 | `ChatContextBuilder` | `chat_screen_test.dart`, `chat_context_etapa0_test.dart` |
| `lib/services/chat_expense_action_service.dart` | 687 | `ChatExpenseActionKind`, `ChatExpenseActionStatus`, `ChatExpensePatch`, `ChatExpenseActionProposal`, +1 | `chat_expense_action_service_test.dart`, `chat_expense_action_card_test.dart` |
| `lib/services/chat_signal_selector.dart` | 701 | `ChatHistoryTarget`, `ChatHistoryRequest`, `ChatSignalSelection`, `ChatSignalSelector` | `chat_context_etapa0_test.dart`, `chat_expense_action_service_test.dart` |
| `lib/services/connectivity_service.dart` | 86 | `ConnectivityService` | `scan_queue_auto_open_test.dart`, `scan_queue_provider_test.dart`, `settings_provider_rate_cache_test.dart`, +13 |
| `lib/services/csv_import_service.dart` | 282 | `CsvImportService` | `csv_import_screen_test.dart`, `csv_import_service_test.dart` |
| `lib/services/device_file_saver.dart` | 37 | `DeviceFileSaver` | - |
| `lib/services/document_scanner_service.dart` | 66 | `DocumentScannerService` | - |
| `lib/services/exchange_rate_service.dart` | 1155 | `ExchangeRatesData`, `PendingPurgeMutationType`, `PendingPurgeOperation`, `ExchangeRateService` | `gasto_provider_rate_cache_test.dart`, `settings_provider_rate_cache_test.dart`, `exchange_rate_service_cache_purge_test.dart`, +1 |
| `lib/services/export_service.dart` | 117 | `ExportService` | `csv_import_parser_and_rates_test.dart`, `export_service_test.dart` |
| `lib/services/feature_discovery_service.dart` | 198 | `FeatureDiscoveryService` | `feature_discovery_service_test.dart` |
| `lib/services/historical_rate_book_loader.dart` | 88 | `HistoricalRateBookLoader` | `csv_import_screen_test.dart` |
| `lib/services/image_service.dart` | 146 | `ImageService` | `sync_service_delete_account_test.dart` |
| `lib/services/local_ocr_service.dart` | 259 | `LocalOcrResult`, `OcrQualityScore`, `LocalOcrService` | `scan_queue_auto_open_test.dart`, `scan_screen_test.dart`, `local_ocr_service_test.dart`, +1 |
| `lib/services/notification_service.dart` | 1176 | `PendingLaunchAction`, `NotificationService` | `scan_queue_auto_open_test.dart`, `settings_provider_notifications_test.dart`, `main_screen_auto_open_test.dart`, +7 |
| `lib/services/price_radar_override_store.dart` | 66 | `PriceRadarOverrideStore` | `price_radar_override_store_test.dart` |
| `lib/services/profile_avatar_service.dart` | 405 | `ProfileAvatarService` | `more_screen_test.dart`, `profile_avatar_service_test.dart` |
| `lib/services/quick_capture_intent_service.dart` | 170 | `QuickCaptureActionKind`, `QuickCaptureEvent`, `QuickCaptureIntentService` | `main_screen_auto_open_test.dart`, `main_screen_quick_capture_test.dart`, `quick_capture_intent_service_test.dart` |
| `lib/services/receipt_photo_registry.dart` | 362 | `ReceiptPhotoRegistry` | `backup_zip_service_test.dart`, `receipt_photo_registry_test.dart` |
| `lib/services/review_prompt_service.dart` | 266 | `InAppReviewClient`, `PlayInAppReviewClient`, `ReviewPromptService` | `backup_sqlite_roundtrip_test.dart`, `csv_import_service_test.dart`, `review_prompt_service_test.dart` |
| `lib/services/scan_review_gate.dart` | 112 | `ScanReviewOrigin`, `ScanReviewGate`, `NoOpScanReviewGate`, `ScanReviewGateRegistry` | `main_screen_auto_open_test.dart`, `global_scan_queue_banner_test.dart` |
| `lib/services/semantic_validator.dart` | 94 | `SemanticValidator`, `SemanticValidationResult` | `scan_queue_auto_open_test.dart`, `semantic_validator_test.dart` |
| `lib/services/sync_conflict_resolver.dart` | 132 | `AccionReconciliacion`, `ConflictoTombstoneRemoto`, `ConflictoEdicionConcurrente` | `sync_conflict_resolver_test.dart`, `sync_orchestration_test.dart` |
| `lib/services/sync_coordinator.dart` | 400 | `SyncTrigger`, `SyncStatus`, `SyncState`, `SyncCoordinator` | `habitos_provider_test.dart`, `dashboard_screen_test.dart`, `main_screen_auto_open_test.dart`, +7 |
| `lib/services/sync_service.dart` | 1886 | `SyncRunReport`, `SyncService` | `main_screen_auto_open_test.dart`, `main_screen_launch_action_test.dart`, `main_screen_quick_capture_test.dart`, +10 |
| `lib/services/update_service.dart` | 233 | `UpdateInfo`, `UpdateService` | `more_screen_test.dart`, `update_service_test.dart` |
| `lib/services/welcome_email_service.dart` | 228 | `WelcomeEmailService` | `welcome_email_service_test.dart` |

## ui/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/ui/screens/analysis_drilldown_screen.dart` | 894 | `AnalysisDrilldownMode`, `AnalysisDrilldownSort`, `AnalysisDrilldownScreen` | `analysis_drilldown_screen_test.dart` |
| `lib/ui/screens/analysis_screen.dart` | 1107 | `AnalysisScreen` | `analysis_screen_redesign_test.dart`, `dashboard_category_budget_test.dart`, `lote_4_ui_resilience_and_performance_test.dart`, +1 |
| `lib/ui/screens/backup_restore_screen.dart` | 1421 | `BackupRestoreScreen` | `backup_restore_screen_test.dart` |
| `lib/ui/screens/chat_screen.dart` | 2472 | `ChatSuggestion`, `ChatScreen` | `chat_screen_test.dart` |
| `lib/ui/screens/commitments_screen.dart` | 1162 | `CommitmentsScreen` | - |
| `lib/ui/screens/csv_import_screen.dart` | 1264 | `CsvImportScreen` | `csv_import_screen_test.dart` |
| `lib/ui/screens/currency_calculator_screen.dart` | 970 | `TipoTasaCalculadora`, `CurrencyCalculatorScreen` | `currency_calculator_screen_test.dart`, `main_screen_launch_action_test.dart` |
| `lib/ui/screens/dashboard_screen.dart` | 1683 | `DashboardScreen` | `dashboard_screen_test.dart`, `dashboard_day_zero_ux_test.dart`, `periodo_observado_ui_test.dart`, +1 |
| `lib/ui/screens/expense_history_screen.dart` | 1270 | `ExpenseHistoryScreen`, `ExpenseHistoryScreenState` | `dashboard_search_test.dart`, `expense_history_screen_test.dart`, `lote_4_ui_resilience_and_performance_test.dart`, +1 |
| `lib/ui/screens/main_screen.dart` | 1387 | `MainScreen` | `main_screen_auto_open_test.dart`, `main_screen_launch_action_test.dart`, `main_screen_no_auto_repair_test.dart`, +4 |
| `lib/ui/screens/more_screen.dart` | 2395 | `MoreSubView`, `MoreScreen`, `MoreScreenState` | `more_screen_test.dart`, `more_screen_copy_and_dialogs_test.dart` |
| `lib/ui/screens/price_list_detail_screen.dart` | 501 | `PriceListDetailResult`, `RadarPriceListDeleter`, `PriceListDetailScreen` | - |
| `lib/ui/screens/price_radar_screen.dart` | 2825 | `PriceRadarEntriesLoader`, `PriceRadarGastoLoader`, `PriceListScannerCallback`, `RadarObservationDeleter`, +2 | `price_radar_price_list_flow_test.dart`, `price_radar_screen_test.dart`, `shopping_list_screen_test.dart` |
| `lib/ui/screens/receipt_gallery_screen.dart` | 571 | `ReceiptGalleryScreen` | `receipt_gallery_screen_test.dart` |
| `lib/ui/screens/review_expense_screen.dart` | 5439 | `MetodoLiquidacionUsd`, `ReviewExpenseScreen` | `duplicate_expense_flow_test.dart`, `review_expense_frequent_commerces_test.dart`, `review_expense_price_history_test.dart`, +3 |
| `lib/ui/screens/review_price_list_screen.dart` | 1467 | `RadarObservationsBatchSaver`, `FrequentCommercesLoader`, `RadarPhotoPersister`, `ReviewPriceListScreen` | `review_price_list_screen_test.dart` |
| `lib/ui/screens/scan_screen.dart` | 294 | `ScanScreen` | `scan_screen_test.dart` |
| `lib/ui/screens/shopping_list_screen.dart` | 660 | `ShoppingListScreen` | `shopping_list_screen_test.dart`, `radar_integrations_test.dart` |
| `lib/ui/widgets/ai_insight_card.dart` | 356 | `AiInsightCard` | `ai_insight_card_test.dart`, `dashboard_day_zero_ux_test.dart`, `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/app_bar_month_selector.dart` | 211 | `AppBarMonthSelector` | `app_bar_month_selector_test.dart`, `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/app_bar_privacy_button.dart` | 72 | `AppBarPrivacyButton` | `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/auth_modal_sheet.dart` | 331 | `AuthEmailDialog` | `auth_dialog_test.dart` |
| `lib/ui/widgets/bcv_legal_disclaimer_card.dart` | 87 | `BcvLegalDisclaimerCard` | - |
| `lib/ui/widgets/budget_bottom_sheet.dart` | 972 | `BudgetBottomSheet` | `budget_bottom_sheet_test.dart`, `sheet_geometry_test.dart` |
| `lib/ui/widgets/category_chart.dart` | 837 | `CategoryChart` | `dashboard_screen_test.dart`, `category_chart_test.dart`, `currency_display_test.dart`, +2 |
| `lib/ui/widgets/chat_expense_action_card.dart` | 844 | `ChatExpenseActionCard` | `chat_expense_action_card_test.dart` |
| `lib/ui/widgets/commitment_template_sheet.dart` | 744 | `CommitmentTemplateSheet` | `commitments_ui_test.dart` |
| `lib/ui/widgets/commitment_urgent_banner.dart` | 174 | `CommitmentUrgentBanner` | `commitments_ui_test.dart` |
| `lib/ui/widgets/currency_lens_dropdown.dart` | 132 | `CurrencyLensDropdown` | `analysis_screen_redesign_test.dart` |
| `lib/ui/widgets/currency_radiography_card.dart` | 273 | `CurrencyRadiographyCard` | `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/daily_evolution_card.dart` | 425 | `DailyEvolutionCard` | `daily_evolution_card_test.dart`, `periodo_observado_ui_test.dart`, `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/expense_card.dart` | 863 | `ExpenseCard` | `duplicate_expense_flow_test.dart`, `commitments_ui_test.dart`, `currency_display_test.dart`, +2 |
| `lib/ui/widgets/frequent_commerce_chips.dart` | 209 | `FrequentCommerceChips` | `review_expense_frequent_commerces_test.dart` |
| `lib/ui/widgets/global_scan_queue_banner.dart` | 778 | `GlobalScanQueueBanner` | `global_scan_queue_banner_test.dart` |
| `lib/ui/widgets/habit_streak_card.dart` | 623 | `HabitStreakCard` | `habit_streak_card_test.dart` |
| `lib/ui/widgets/habits_detail_sheet.dart` | 935 | `HabitsDetailSheet` | `habit_streak_card_test.dart` |
| `lib/ui/widgets/month_selector_bar.dart` | 241 | `MonthSelectorBar` | `month_selector_bar_test.dart` |
| `lib/ui/widgets/more/more_rates_card.dart` | 246 | `MoreRatesCard` | - |
| `lib/ui/widgets/more/more_tools_grid.dart` | 304 | `MoreToolsGrid` | `price_radar_screen_test.dart` |
| `lib/ui/widgets/pending_expense_card.dart` | 279 | `PendingExpenseCard` | `lote_4_ui_resilience_and_performance_test.dart`, `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/price_radar_highlights_card.dart` | 322 | `PriceRadarHighlightsCard` | `radar_integrations_test.dart` |
| `lib/ui/widgets/price_radar_measure_sheet.dart` | 531 | `RadarMeasureSheetResult`, `PriceRadarMeasureSheet` | - |
| `lib/ui/widgets/purchase_radiography_card.dart` | 386 | `PurchaseSizeBucket`, `PurchaseRadiographyCard` | `analysis_drilldown_screen_test.dart`, `privacy_mode_ux22_test.dart` |
| `lib/ui/widgets/receipt_viewer_dialog.dart` | 273 | `ReceiptViewerDialog` | `receipt_viewer_dialog_test.dart` |
| `lib/ui/widgets/summary_card.dart` | 858 | `SummaryCard` | `dashboard_category_budget_test.dart`, `commitments_ui_test.dart`, `currency_display_test.dart`, +4 |
| `lib/ui/widgets/update_dialog.dart` | 150 | `UpdateDialog` | - |
| `lib/ui/widgets/voice_expense_sheet.dart` | 1210 | `VoiceExpenseSheet` | `sheet_geometry_test.dart`, `voice_expense_sheet_test.dart` |
| `lib/ui/widgets/voice_price_list_sheet.dart` | 388 | `VoicePriceListSheet` | - |

## (raiz)/

| Archivo | Líneas | Símbolos | Pruebas |
|---|---|---|---|
| `lib/firebase_options.dart` | 34 | `DefaultFirebaseOptions` | - |
| `lib/main.dart` | 103 | `GastoScanApp` | - |
