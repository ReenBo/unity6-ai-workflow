# SUIF Addressables ScriptableObject -> DTO Architecture Standard (Unity 6.6+)

> **Mandatory Rule:** Static UI content, catalogs, presets, icons, and shared materials MUST live in Addressables `ScriptableObject` catalogs (`IDtoSource<TDto>`) and flow strictly through `DTO -> ServiceProvider -> Model -> View`, eliminating all static data storage from Models, ViewModels, Formatters, and Views.

---

## 1. Authoring Source (`ScriptableObject` + Native `Dictionary`)

* **Native Dictionary Serialization (`Unity 6000.6+`)**: Declare authoring maps directly with `[SerializeField] private Dictionary<TKey, TEntry> _entries = new();` on `ScriptableObject` assets implementing `IDtoSource<TDto>`. Legacy `ISerializationCallbackReceiver` list wrappers are prohibited for new catalogs.
* **Extensible String Keys for Hot-Add Content**: Use `string` keys (e.g., `"CYB_01"`, `"PopupIntercept"`) for catalogs that must accept new entries via remote Addressables updates without recompiling C# enums or `switch` statements.
* **Zero Fallback Hardcode**: Never embed `CreateDefault...()` data methods or hardcoded display strings in C# services or formatters; missing Addressables keys must fail loudly in validation tests and startup logs.

---

## 2. ServiceProvider & Memory Lifecycle (`IDataProvider` + `IDataLease<TDto>`)

* **No `ScriptableObject` Leaks**: Services, Models, ViewModels, and Views must NEVER hold direct references to `ScriptableObject` assets or `[SerializeField]` scene catalog slots. `IDataProvider` projects the SO into an immutable `readonly struct` DTO snapshot (`ReadOnlyCatalogCache<TKey, TDto>`).
* **Zero-Alloc Dual Cache (`ReadOnlyCatalogCache<TKey, TDto>`)**: Store a flat `TDto[]` array (`AsSpan()` / indexer) for `FixedElementPool` iteration without `IReadOnlyDictionary` enumerator boxing, alongside a `Dictionary<TKey, int>` index for $O(1)$ lookups.
* **Retention Modes**:
  * `DataRetentionMode.ReleaseSourceAfterExtract`: For pure text/numeric/color/vector catalogs. Releases the Addressables `AsyncOperationHandle` immediately after DTO projection while keeping the lightweight DTO cached until `RefCount == 0`.
  * `DataRetentionMode.RetainAsset`: For catalogs holding `Sprite`, `SpriteAtlas`, `Material`, or `Texture2D`. Retains the `AsyncOperationHandle` until all `IDataLease<TDto>` holders dispose and `RefCount` reaches `0`.
* **Async RefCount Invariant**: In concurrent `AcquireAsync` deduplication paths, always increment `entry.RefCount++` *before* `finally { CleanupIfUnused(...); }` runs so completed loads are never evicted before returning the lease.
* **Scoped Service Leases**: Bootstrap catalogs preload in parallel at startup (`UniTask.WhenAll`); module catalogs acquire via `IShowcaseModuleService.AcquireAsync(ct)` before `UIFlow.OpenAsync<TView>(ct)` and release on window close or screen exit.

---

## 3. Visuals, Batching & Remote Shader Safety

* **Icons & Atlases**: Pack domain UI icons into a single `SpriteAtlas` (`SpritePackerMode.SpriteAtlasV2`) and reference `Sprite` directly in catalog entries so Addressables tracks the atlas dependency automatically and UITK batches slots together.
* **Custom UITK Materials**: Materials assigned to `style.unityMaterial` MUST use a URP UI Shader Graph (`UITKBasicTemplate.shadergraph`) or valid UITK shader pass (never legacy `UnityUIE.cginc`), share **one static `Material` asset** per homogeneous slot group with per-item tint/parameters driven via `Vertex.tint` / `unityBackgroundImageTintColor`, and register the shader in `GraphicsSettings.AlwaysIncludedShaders` so remote Addressables updates never fail due to shader stripping.
* **Bundle Packing**: Group UI data assets into `Pack Together` Addressables groups (`UI_Data_Bootstrap`, `UI_Data_Modules`) with `ContentUpdateGroupSchema` to minimize WebGL2 HTTP requests.
