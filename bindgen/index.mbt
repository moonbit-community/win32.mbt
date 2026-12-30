///|
fn type_item_key(identity : @metadata.TypeIdentity) -> String {
  "type:\{identity.stable_key()}"
}

///|
fn member_item_key(member_key : String) -> String {
  "member:\{member_key}"
}

///|
fn factory_kind_name(kind : @metadata.RuntimeFactoryKind) -> String {
  match kind {
    ActivatableRuntimeFactory => "activatable"
    StaticRuntimeFactory => "static"
    ComposableRuntimeFactory => "composable"
  }
}

///|
fn class_method_item_key(
  class_identity : @metadata.TypeIdentity,
  exposure : @metadata.RuntimeFactoryExposure,
  target_method_key : String?,
) -> String {
  let target = match exposure.factory_type {
    Some(factory_type) => factory_type.stable_key()
    None => "default"
  }
  let target_member = target_method_key.unwrap_or("default")
  "class-member:\{class_identity.stable_key()}\u0000" +
  "\{factory_kind_name(exposure.kind)}\u0000\{target}\u0000\{target_member}"
}

///|
fn category_for(
  hierarchy : @metadata.TypeHierarchyIndex,
  identity : @metadata.TypeIdentity,
) -> @metadata.MetadataTypeCategory raise BindgenError {
  match hierarchy.type_by_identity(identity) {
    Some(node) => node.category
    None =>
      bindgen_fail(
        "type hierarchy has no node for \{identity.serialized_name()}",
      )
  }
}

///|
fn type_item_kind(
  file_kind : @metadata.MetadataFileKind,
  category : @metadata.MetadataTypeCategory,
) -> BindgenItemKind {
  match file_kind {
    CliWin32Metadata => Win32TypeItem
    WinRtMetadata =>
      match category {
        RuntimeClassMetadataType => WinRtRuntimeClassItem
        DelegateMetadataType => WinRtDelegateItem
        _ => WinRtTypeItem
      }
  }
}

///|
fn type_projection_eligible(
  type_model : @metadata.MetadataType,
  category : @metadata.MetadataTypeCategory,
) -> Bool {
  type_model.projection_eligible &&
  category != AttributeMetadataType &&
  type_model.identity.metadata_name() != "<Module>" &&
  !type_model.identity.namespace_name().is_empty() &&
  !(category == ClassMetadataType &&
  type_model.identity.metadata_name() == "Apis")
}

///|
fn type_identity_item(
  entry : @metadata.ResolvedTypeEntry,
  universe : @metadata.ResolvedUniverse,
  hierarchy : @metadata.TypeHierarchyIndex,
) -> IndexedItem raise BindgenError {
  let model = universe.models[entry.model_index]
  let type_model = model.types[entry.type_index]
  let category = category_for(hierarchy, entry.identity)
  let eligible = type_projection_eligible(type_model, category)
  let kind = if eligible {
    type_item_kind(model.file_kind, category)
  } else {
    DependencyOnlyTypeItem
  }
  {
    identity: {
      canonical_key: type_item_key(entry.identity),
      namespace_name: entry.identity.namespace_name(),
      type_name: public_type_name(entry.identity),
      member_name: None,
      kind,
      source_file: type_model.source.source_file,
      source_table: type_model.source.table.name(),
      source_rid: type_model.source.rid,
    },
    public_scope: if eligible {
      PackageApiScope
    } else {
      InternalApiScope
    },
    projected_member_name: None,
    naming_signature: "",
    naming_qualifiers: match entry.identity.assembly_name() {
      Some(name) => [stable_lower_snake(name)]
      None => []
    },
    equivalence_key: None,
    surface_abi: None,
    location: IndexedType(entry.model_index, entry.type_index),
    type_identity: entry.identity,
    type_category: category,
    projection_eligible: eligible,
  }
}

///|
fn located_member_eligible(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
) -> Bool {
  let type_model = universe.models[member_entry.model_index].types[member_entry.type_index]
  match member_entry.location {
    ResolvedField(index) => type_model.fields[index].projection_eligible
    ResolvedMethod(index) => type_model.methods[index].projection_eligible
    ResolvedProperty(index) => type_model.properties[index].projection_eligible
    ResolvedEvent(index) => type_model.events[index].projection_eligible
  }
}

///|
fn member_source(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
) -> @metadata.SourceToken {
  let type_model = universe.models[member_entry.model_index].types[member_entry.type_index]
  match member_entry.location {
    ResolvedField(index) => type_model.fields[index].source
    ResolvedMethod(index) => type_model.methods[index].source
    ResolvedProperty(index) => type_model.properties[index].source
    ResolvedEvent(index) => type_model.events[index].source
  }
}

///|
fn indexed_member_location(
  member_entry : @metadata.ResolvedMember,
) -> IndexedLocation {
  match member_entry.location {
    ResolvedField(index) =>
      IndexedField(member_entry.model_index, member_entry.type_index, index)
    ResolvedMethod(index) =>
      IndexedMethod(member_entry.model_index, member_entry.type_index, index)
    ResolvedProperty(index) =>
      IndexedProperty(member_entry.model_index, member_entry.type_index, index)
    ResolvedEvent(index) =>
      IndexedEvent(member_entry.model_index, member_entry.type_index, index)
  }
}

///|
fn member_item_kind(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
  category : @metadata.MetadataTypeCategory,
) -> BindgenItemKind? {
  let model = universe.models[member_entry.model_index]
  let type_model = model.types[member_entry.type_index]
  match member_entry.location {
    ResolvedField(index) => {
      let field = type_model.fields[index]
      if field.attributes.is_literal && field.constant is Some(_) {
        Some(Win32ConstantItem)
      } else {
        None
      }
    }
    ResolvedMethod(index) => {
      let method_model = type_model.methods[index]
      if method_model.pinvoke is Some(_) {
        Some(Win32FunctionItem)
      } else if category == InterfaceMetadataType {
        Some(
          if model.file_kind == WinRtMetadata {
            WinRtInterfaceMethodItem
          } else {
            Win32InterfaceMethodItem
          },
        )
      } else if category == DelegateMetadataType &&
        model.file_kind == WinRtMetadata {
        Some(WinRtInterfaceMethodItem)
      } else {
        None
      }
    }
    ResolvedProperty(_) => Some(PropertyItem)
    ResolvedEvent(_) => Some(EventItem)
  }
}

///|
fn member_ordinary_public(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
  attributes : @metadata.AttributeSemanticIndex,
) -> Bool {
  let model = universe.models[member_entry.model_index]
  let metadata_public = located_member_eligible(member_entry, universe)
  if model.file_kind != WinRtMetadata {
    return metadata_public
  }
  let source = member_source(member_entry, universe)
  attributes
  .winrt_member_visibility(
    member_entry.model_index,
    { table: source.table, row: source.rid, },
    metadata_public,
  )
  .ordinary_public()
}

///|
fn member_public_scope(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
  attributes : @metadata.AttributeSemanticIndex,
  kind : BindgenItemKind,
) -> PublicApiScope {
  let type_model = universe.models[member_entry.model_index].types[member_entry.type_index]
  if !type_model.projection_eligible ||
    !member_ordinary_public(member_entry, universe, attributes) {
    return InternalApiScope
  }
  let is_apis = type_model.identity.metadata_name() == "Apis"
  match kind {
    Win32FunctionItem | Win32ConstantItem if is_apis => PackageApiScope
    _ => TypeApiScope(member_entry.identity.declaring_type)
  }
}

///|
fn member_naming_qualifiers(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
) -> Array[String] {
  let model = universe.models[member_entry.model_index]
  let type_model = model.types[member_entry.type_index]
  let output : Array[String] = []
  if member_entry.location is ResolvedMethod(method_index) &&
    type_model.methods[method_index].pinvoke is Some(info) {
    output.push(stable_lower_snake(info.dll_name))
    output.push(stable_lower_snake(info.entry_point))
  }
  match member_entry.identity.declaring_type.assembly_name() {
    Some(name) => output.push(stable_lower_snake(name))
    None => ()
  }
  output
}

///|
fn member_equivalence_key(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
) -> String? {
  guard member_entry.location is ResolvedMethod(method_index) else {
    return None
  }
  let method_model = universe.models[member_entry.model_index].types[member_entry.type_index].methods[method_index]
  guard method_model.pinvoke is Some(info) else { return None }
  Some(
    "pinvoke\u0000\{info.dll_name.to_lower()}\u0000" +
    "\{info.entry_point}\u0000\{info.raw_mapping_flags}\u0000" +
    member_entry.identity.normalized_signature,
  )
}

///|
fn overload_attribute_context(
  member_entry : @metadata.ResolvedMember,
  source : @metadata.SourceToken,
) -> String {
  "\{source.source_file}:\{source.table.name()}#\{source.rid} (" +
  "\{member_entry.identity.declaring_type.serialized_name()}." +
  "\{member_entry.identity.metadata_name})"
}

///|
fn validate_overload_attribute_arguments(
  arguments : ArrayView[Array[String]],
  context : String,
) -> String? raise BindgenError {
  if arguments.is_empty() {
    return None
  }
  if arguments.length() != 1 {
    return bindgen_fail(
      "invalid WinRT OverloadAttribute at \{context}: duplicate attribute rows",
    )
  }
  let values = arguments[0]
  if values.length() != 1 {
    return bindgen_fail(
      "invalid WinRT OverloadAttribute at \{context}: " +
      "expected exactly one string argument",
    )
  }
  if values[0].is_empty() {
    return bindgen_fail(
      "invalid WinRT OverloadAttribute at \{context}: name must not be empty",
    )
  }
  Some(values[0])
}

///|
fn winrt_overload_projection_name(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
  attributes : @metadata.AttributeSemanticIndex,
  kind : BindgenItemKind,
) -> String? raise BindgenError {
  let model = universe.models[member_entry.model_index]
  if !(kind is (WinRtInterfaceMethodItem | WinRtClassMethodItem)) ||
    model.file_kind != WinRtMetadata {
    return None
  }
  guard member_entry.location is ResolvedMethod(method_index) else {
    return None
  }
  let method_model = model.types[member_entry.type_index].methods[method_index]
  let source = method_model.source
  let arguments : Array[Array[String]] = []
  for
    attribute in attributes.for_owner(member_entry.model_index, {
      table: MethodDef,
      row: source.rid,
    }) {
    if attribute.kind == OverloadAttributeSemantic {
      arguments.push(attribute.string_arguments.copy())
    }
  }
  validate_overload_attribute_arguments(
    arguments,
    overload_attribute_context(member_entry, source),
  )
}

///|
fn indexed_member(
  member_entry : @metadata.ResolvedMember,
  universe : @metadata.ResolvedUniverse,
  hierarchy : @metadata.TypeHierarchyIndex,
  attributes : @metadata.AttributeSemanticIndex,
) -> IndexedItem? raise BindgenError {
  let category = category_for(hierarchy, member_entry.identity.declaring_type)
  guard member_item_kind(member_entry, universe, category) is Some(kind) else {
    return None
  }
  let source = member_source(member_entry, universe)
  let public_scope = member_public_scope(
    member_entry, universe, attributes, kind,
  )
  let canonical_key = member_item_key(member_entry.stable_key)
  Some({
    identity: {
      canonical_key,
      namespace_name: member_entry.identity.declaring_type.namespace_name(),
      type_name: public_type_name(member_entry.identity.declaring_type),
      member_name: Some(member_entry.identity.metadata_name),
      kind,
      source_file: source.source_file,
      source_table: source.table.name(),
      source_rid: source.rid,
    },
    public_scope,
    projected_member_name: winrt_overload_projection_name(
      member_entry, universe, attributes, kind,
    ),
    naming_signature: member_entry.identity.normalized_signature,
    naming_qualifiers: member_naming_qualifiers(member_entry, universe),
    equivalence_key: member_equivalence_key(member_entry, universe),
    surface_abi: if member_entry.location is ResolvedMethod(_) {
      Some({ surface_member_key: canonical_key, abi_target_key: canonical_key, })
    } else {
      None
    },
    location: indexed_member_location(member_entry),
    type_identity: member_entry.identity.declaring_type,
    type_category: category,
    projection_eligible: public_scope != InternalApiScope,
  })
}

///|
fn indexed_item_context(item : IndexedItem) -> String {
  "\{item.identity.source_file}:\{item.identity.source_table}" +
  "#\{item.identity.source_rid} (\{item.identity.display_name()})"
}

///|
fn validate_winrt_overload_groups(
  items : ArrayView[IndexedItem],
) -> Unit raise BindgenError {
  let groups : Map[String, Array[IndexedItem]] = Map([])
  for item in items {
    if item.identity.kind != WinRtInterfaceMethodItem ||
      item.public_scope == InternalApiScope ||
      !(item.location is IndexedMethod(_, _, _)) {
      continue
    }
    guard item.identity.member_name is Some(metadata_name) else { continue }
    let key = "\{item.type_identity.stable_key()}\u0000\{metadata_name}"
    match groups.get(key) {
      Some(group) => group.push(item)
      None => groups[key] = [item]
    }
  }
  for _, group in groups {
    if group.length() < 2 {
      continue
    }
    let names : Map[String, Unit] = Map([])
    for item in group {
      guard item.projected_member_name is Some(name) else {
        return bindgen_fail(
          "invalid WinRT overload group at \{indexed_item_context(item)}: " +
          "overloaded method is missing OverloadAttribute",
        )
      }
      if names.contains(name) {
        return bindgen_fail(
          "invalid WinRT overload group at \{indexed_item_context(item)}: " +
          "duplicate projected name \{name}",
        )
      }
      names[name] = ()
    }
  }
}

///|
fn composable_factory_is_public(
  exposure : @metadata.RuntimeFactoryExposure,
) -> Bool {
  if exposure.kind != ComposableRuntimeFactory {
    return true
  }
  for value in exposure.semantic.integer_arguments {
    match value {
      AttributeSemanticSigned(1L) | AttributeSemanticUnsigned(1UL) =>
        return false
      AttributeSemanticSigned(2L) | AttributeSemanticUnsigned(2UL) =>
        return true
      _ => ()
    }
  }
  false
}

///|
fn class_instance_method_item_key(
  class_identity : @metadata.TypeIdentity,
  surface_member_key : String,
  abi_target_key : String,
) -> String {
  "class-member:\{class_identity.stable_key()}\u0000instance\u0000" +
  "\{surface_member_key}\u0000\{abi_target_key}"
}

///|
fn resolved_reference_named_identity(
  universe : @metadata.ResolvedUniverse,
  model_index : Int32,
  reference : @metadata.ResolvedTypeReference,
) -> @metadata.TypeIdentity? raise {
  match reference {
    ResolvedNamedType(identity) => Some(identity)
    ResolvedTypeSpecification(signature) => {
      let token = match signature {
        ClassType(token) | ValueType(token) | GenericInstance(_, token, _) =>
          Some(token)
        RequiredModifier(_, inner)
        | OptionalModifier(_, inner)
        | Pinned(inner) => {
          let mut current = inner
          let mut result : @metadata.DecodedIndex? = None
          for _ in 0..<64 {
            match current {
              ClassType(token)
              | ValueType(token)
              | GenericInstance(_, token, _) => {
                result = Some(token)
                break
              }
              RequiredModifier(_, next)
              | OptionalModifier(_, next)
              | Pinned(next) => current = next
              _ => break
            }
          }
          result
        }
        _ => None
      }
      match token {
        Some(token) =>
          match universe.resolve_type_token(model_index, token) {
            Some(ResolvedNamedType(identity)) => Some(identity)
            _ => None
          }
        None => None
      }
    }
  }
}

///|
fn interface_reaches_identity(
  universe : @metadata.ResolvedUniverse,
  hierarchy : @metadata.TypeHierarchyIndex,
  identity : @metadata.TypeIdentity,
  target : @metadata.TypeIdentity,
  visiting : Map[String, Unit],
) -> Bool raise {
  if identity == target {
    return true
  }
  let key = identity.stable_key()
  if visiting.contains(key) {
    return false
  }
  visiting[key] = ()
  guard hierarchy.type_by_identity(identity) is Some(node) else {
    visiting.remove(key)
    return false
  }
  for variant in node.variants {
    for reference in variant.interfaces {
      guard resolved_reference_named_identity(
          universe,
          variant.model_index,
          reference,
        )
        is Some(base_identity) else {
        continue
      }
      if interface_reaches_identity(
          universe, hierarchy, base_identity, target, visiting,
        ) {
        visiting.remove(key)
        return true
      }
    }
  }
  visiting.remove(key)
  false
}

///|
fn runtime_variant_exposes_method(
  variant : @metadata.ResolvedRuntimeClassVariant,
  declaration_type : @metadata.TypeIdentity,
  universe : @metadata.ResolvedUniverse,
  hierarchy : @metadata.TypeHierarchyIndex,
) -> Bool raise {
  for interface_ in variant.interfaces {
    if !interface_.visibility.ordinary_public() {
      continue
    }
    guard resolved_reference_named_identity(
        universe,
        variant.model_index,
        interface_.reference,
      )
      is Some(interface_identity) else {
      continue
    }
    if interface_reaches_identity(
        universe,
        hierarchy,
        interface_identity,
        declaration_type,
        Map([]),
      ) {
      return true
    }
  }
  false
}

///|
fn indexed_runtime_class_instance_methods(
  runtime_classes : @metadata.RuntimeClassIndex,
  hierarchy : @metadata.TypeHierarchyIndex,
  universe : @metadata.ResolvedUniverse,
  attributes : @metadata.AttributeSemanticIndex,
) -> Array[IndexedItem] raise {
  let output : Array[IndexedItem] = []
  let seen : Map[String, Unit] = Map([])
  let implementations = @metadata.build_resolved_method_implementations(
    universe,
  )
  let by_class : Map[String, Array[@metadata.ResolvedMethodImplementation]] = Map([],
  )
  for implementation in implementations {
    let key = implementation.class_identity.stable_key()
    match by_class.get(key) {
      Some(values) => values.push(implementation)
      None => by_class[key] = [implementation]
    }
  }
  for class_index, runtime_class in runtime_classes.classes {
    let category = category_for(hierarchy, runtime_class.identity)
    let class_implementations = by_class
      .get(runtime_class.identity.stable_key())
      .unwrap_or([])
    for variant_index, variant in runtime_class.variants {
      for implementation in class_implementations {
        if implementation.body.model_index != variant.model_index ||
          implementation.body.type_index != variant.type_index {
          continue
        }
        if !member_ordinary_public(implementation.body, universe, attributes) ||
          !runtime_variant_exposes_method(
            variant,
            implementation.declaration.identity.declaring_type,
            universe,
            hierarchy,
          ) {
          continue
        }
        guard indexed_member(
            implementation.declaration,
            universe,
            hierarchy,
            attributes,
          )
          is Some(target) else {
          continue
        }
        if target.identity.kind != WinRtInterfaceMethodItem {
          continue
        }
        let surface_key = member_item_key(implementation.body.stable_key)
        let target_key = target.identity.canonical_key
        let canonical_key = class_instance_method_item_key(
          runtime_class.identity,
          surface_key,
          target_key,
        )
        if seen.contains(canonical_key) {
          continue
        }
        seen[canonical_key] = ()
        let source = member_source(implementation.body, universe)
        let surface_name = winrt_overload_projection_name(
          implementation.body,
          universe,
          attributes,
          WinRtClassMethodItem,
        )
        let projected_name = match surface_name {
          Some(name) => Some(name)
          None => target.projected_member_name
        }
        output.push({
          identity: {
            canonical_key,
            namespace_name: runtime_class.identity.namespace_name(),
            type_name: public_type_name(runtime_class.identity),
            member_name: Some(implementation.body.identity.metadata_name),
            kind: WinRtClassMethodItem,
            source_file: source.source_file,
            source_table: source.table.name(),
            source_rid: source.rid,
          },
          public_scope: TypeApiScope(runtime_class.identity),
          projected_member_name: projected_name,
          naming_signature: implementation.body.identity.normalized_signature,
          naming_qualifiers: target.naming_qualifiers.copy(),
          equivalence_key: None,
          surface_abi: Some({
            surface_member_key: surface_key,
            abi_target_key: target_key,
          }),
          location: IndexedRuntimeClassInstanceMethod(
            class_index, variant_index,
          ),
          type_identity: runtime_class.identity,
          type_category: category,
          projection_eligible: true,
        })
      }
    }
  }
  output
}

///|
fn indexed_runtime_class_methods(
  runtime_classes : @metadata.RuntimeClassIndex,
  hierarchy : @metadata.TypeHierarchyIndex,
  universe : @metadata.ResolvedUniverse,
  attributes : @metadata.AttributeSemanticIndex,
) -> Array[IndexedItem] raise BindgenError {
  let output : Array[IndexedItem] = []
  let seen : Map[String, Unit] = Map([])
  for class_index, runtime_class in runtime_classes.classes {
    let category = category_for(hierarchy, runtime_class.identity)
    for variant_index, variant in runtime_class.variants {
      for factory_index, exposure in variant.factories {
        if !composable_factory_is_public(exposure) {
          continue
        }
        match exposure.factory_type {
          None => {
            if exposure.kind != ActivatableRuntimeFactory {
              continue
            }
            let canonical_key = class_method_item_key(
              runtime_class.identity,
              exposure,
              None,
            )
            if seen.contains(canonical_key) {
              continue
            }
            seen[canonical_key] = ()
            output.push({
              identity: {
                canonical_key,
                namespace_name: runtime_class.identity.namespace_name(),
                type_name: public_type_name(runtime_class.identity),
                member_name: Some("new"),
                kind: WinRtClassMethodItem,
                source_file: variant.source.source_file,
                source_table: variant.source.table.name(),
                source_rid: variant.source.rid,
              },
              public_scope: TypeApiScope(runtime_class.identity),
              projected_member_name: Some("new"),
              naming_signature: "default-constructor",
              naming_qualifiers: [],
              equivalence_key: None,
              surface_abi: None,
              location: IndexedRuntimeClassMethod(
                class_index,
                variant_index,
                factory_index,
                None,
              ),
              type_identity: runtime_class.identity,
              type_category: category,
              projection_eligible: true,
            })
          }
          Some(factory_type) =>
            for member_entry in universe.members_of(factory_type) {
              guard member_entry.location is ResolvedMethod(method_index) else {
                continue
              }
              guard indexed_member(
                  member_entry, universe, hierarchy, attributes,
                )
                is Some(target) else {
                continue
              }
              if target.identity.kind != WinRtInterfaceMethodItem {
                continue
              }
              if !member_ordinary_public(member_entry, universe, attributes) {
                continue
              }
              let canonical_key = class_method_item_key(
                runtime_class.identity,
                exposure,
                Some(target.identity.canonical_key),
              )
              if seen.contains(canonical_key) {
                continue
              }
              seen[canonical_key] = ()
              let method_model = universe.models[member_entry.model_index].types[member_entry.type_index].methods[method_index]
              let composable_new = exposure.kind == ComposableRuntimeFactory &&
                method_model.signature.parameters.length() == 2
              output.push({
                identity: {
                  canonical_key,
                  namespace_name: runtime_class.identity.namespace_name(),
                  type_name: public_type_name(runtime_class.identity),
                  member_name: target.identity.member_name,
                  kind: WinRtClassMethodItem,
                  source_file: target.identity.source_file,
                  source_table: target.identity.source_table,
                  source_rid: target.identity.source_rid,
                },
                public_scope: TypeApiScope(runtime_class.identity),
                projected_member_name: if composable_new {
                  Some("new")
                } else {
                  target.projected_member_name
                },
                naming_signature: target.naming_signature,
                naming_qualifiers: target.naming_qualifiers.copy(),
                equivalence_key: None,
                surface_abi: Some({
                  surface_member_key: target.identity.canonical_key,
                  abi_target_key: target.identity.canonical_key,
                }),
                location: IndexedRuntimeClassMethod(
                  class_index,
                  variant_index,
                  factory_index,
                  Some(target.identity.canonical_key),
                ),
                type_identity: runtime_class.identity,
                type_category: category,
                projection_eligible: true,
              })
            }
        }
      }
    }
  }
  output
}

///|
fn add_dependency(
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  from_key : String,
  to_key : String,
  kind : DependencyKind,
  detail : String,
) -> Unit {
  let key = "\{from_key}\u0000\{to_key}\u0000" +
    "\{kind.stable_name()}\u0000\{detail}"
  if !seen.contains(key) {
    seen[key] = ()
    dependencies.push({ from_key, to_key, kind, detail, })
  }
}

///|
fn add_resolved_reference_dependency(
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  known_type_keys : Map[String, Unit],
  runtime_helpers : Map[String, @metadata.TypeIdentity],
  from_key : String,
  reference : @metadata.ResolvedTypeReference,
  kind : DependencyKind,
  detail : String,
) -> Unit {
  match reference {
    ResolvedNamedType(identity) => {
      let target_key = type_item_key(identity)
      let dependency_kind = if known_type_keys.contains(target_key) {
        kind
      } else {
        runtime_helpers[target_key] = identity
        RuntimeHelperDependency
      }
      add_dependency(
        dependencies, seen, from_key, target_key, dependency_kind, detail,
      )
    }
    ResolvedTypeSpecification(_) => ()
  }
}

///|
fn collect_signature_dependencies(
  universe : @metadata.ResolvedUniverse,
  model_index : Int32,
  from_key : String,
  signature : @metadata.TypeSignature,
  kind : DependencyKind,
  detail : String,
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  known_type_keys : Map[String, Unit],
  runtime_helpers : Map[String, @metadata.TypeIdentity],
) -> Unit raise @metadata.MetadataError {
  match signature {
    Primitive(_) | TypeVariable(_) | MethodVariable(_) => ()
    ClassType(token) | ValueType(token) =>
      match universe.resolve_type_token(model_index, token) {
        Some(reference) =>
          add_resolved_reference_dependency(
            dependencies, seen, known_type_keys, runtime_helpers, from_key, reference,
            kind, detail,
          )
        None => ()
      }
    GenericInstance(_, token, arguments) => {
      match universe.resolve_type_token(model_index, token) {
        Some(reference) =>
          add_resolved_reference_dependency(
            dependencies, seen, known_type_keys, runtime_helpers, from_key, reference,
            kind, detail,
          )
        None => ()
      }
      for index, argument in arguments {
        collect_signature_dependencies(
          universe,
          model_index,
          from_key,
          argument,
          GenericArgumentDependency,
          "\{detail} generic argument \{index}",
          dependencies,
          seen,
          known_type_keys,
          runtime_helpers,
        )
      }
    }
    Pointer(inner)
    | ByRef(inner)
    | SzArray(inner)
    | MultiDimensionalArray(inner, _)
    | RequiredModifier(_, inner)
    | OptionalModifier(_, inner)
    | Pinned(inner) =>
      collect_signature_dependencies(
        universe, model_index, from_key, inner, kind, detail, dependencies, seen,
        known_type_keys, runtime_helpers,
      )
    FunctionPointer(signature) => {
      collect_signature_dependencies(
        universe,
        model_index,
        from_key,
        signature.return_type,
        ReturnTypeDependency,
        "\{detail} callback return",
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
      )
      for index, parameter in signature.parameters {
        collect_signature_dependencies(
          universe,
          model_index,
          from_key,
          parameter,
          ParameterTypeDependency,
          "\{detail} callback parameter \{index}",
          dependencies,
          seen,
          known_type_keys,
          runtime_helpers,
        )
      }
    }
  }
}

///|
fn collect_type_dependencies(
  universe : @metadata.ResolvedUniverse,
  hierarchy : @metadata.TypeHierarchyIndex,
  item : IndexedItem,
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  known_type_keys : Map[String, Unit],
  runtime_helpers : Map[String, @metadata.TypeIdentity],
) -> Unit raise {
  guard item.location is IndexedType(_, _) else { return }
  guard hierarchy.type_by_identity(item.type_identity) is Some(node) else {
    return
  }
  for variant in node.variants {
    match variant.base_type {
      Some(reference) =>
        add_resolved_reference_dependency(
          dependencies,
          seen,
          known_type_keys,
          runtime_helpers,
          item.identity.canonical_key,
          reference,
          BaseTypeDependency,
          "base type",
        )
      None => ()
    }
    for index, reference in variant.interfaces {
      add_resolved_reference_dependency(
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
        item.identity.canonical_key,
        reference,
        InterfaceDependency,
        "interface \{index}",
      )
    }
    let type_model = universe.models[variant.model_index].types[variant.type_index]
    for field in type_model.fields {
      collect_signature_dependencies(
        universe,
        variant.model_index,
        item.identity.canonical_key,
        field.signature,
        FieldTypeDependency,
        "field \{field.name}",
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
      )
    }
  }
}

///|
fn collect_member_dependencies(
  universe : @metadata.ResolvedUniverse,
  item : IndexedItem,
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  known_type_keys : Map[String, Unit],
  runtime_helpers : Map[String, @metadata.TypeIdentity],
) -> Unit raise {
  if item.public_scope != PackageApiScope &&
    item.location
    is (IndexedField(_, _, _)
    | IndexedMethod(_, _, _)
    | IndexedProperty(_, _, _)
    | IndexedEvent(_, _, _)) {
    add_dependency(
      dependencies,
      seen,
      item.identity.canonical_key,
      type_item_key(item.type_identity),
      OwnerTypeDependency,
      "declaring type",
    )
  }
  match item.location {
    IndexedField(model_index, type_index, field_index) => {
      let field = universe.models[model_index].types[type_index].fields[field_index]
      collect_signature_dependencies(
        universe,
        model_index,
        item.identity.canonical_key,
        field.signature,
        FieldTypeDependency,
        "constant type",
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
      )
    }
    IndexedMethod(model_index, type_index, method_index) => {
      let method_model = universe.models[model_index].types[type_index].methods[method_index]
      collect_signature_dependencies(
        universe,
        model_index,
        item.identity.canonical_key,
        method_model.signature.return_type,
        ReturnTypeDependency,
        "return value",
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
      )
      for index, parameter in method_model.signature.parameters {
        collect_signature_dependencies(
          universe,
          model_index,
          item.identity.canonical_key,
          parameter,
          ParameterTypeDependency,
          "parameter \{index}",
          dependencies,
          seen,
          known_type_keys,
          runtime_helpers,
        )
      }
    }
    IndexedProperty(model_index, type_index, property_index) => {
      let property_model = universe.models[model_index].types[type_index].properties[property_index]
      collect_signature_dependencies(
        universe,
        model_index,
        item.identity.canonical_key,
        property_model.signature.property_type,
        ReturnTypeDependency,
        "property value",
        dependencies,
        seen,
        known_type_keys,
        runtime_helpers,
      )
      for index, parameter in property_model.signature.parameters {
        collect_signature_dependencies(
          universe,
          model_index,
          item.identity.canonical_key,
          parameter,
          ParameterTypeDependency,
          "property index parameter \{index}",
          dependencies,
          seen,
          known_type_keys,
          runtime_helpers,
        )
      }
    }
    IndexedEvent(model_index, type_index, event_index) => {
      let event_model = universe.models[model_index].types[type_index].events[event_index]
      match universe.resolve_type_token(model_index, event_model.event_type) {
        Some(reference) =>
          add_resolved_reference_dependency(
            dependencies,
            seen,
            known_type_keys,
            runtime_helpers,
            item.identity.canonical_key,
            reference,
            DelegateDependency,
            "event delegate",
          )
        None => ()
      }
    }
    IndexedRuntimeClassMethod(_, _, _, _)
    | IndexedRuntimeClassInstanceMethod(_, _)
    | IndexedRuntimeHelper(_)
    | IndexedType(_, _) => ()
  }
}

///|
fn collect_runtime_class_method_dependencies(
  runtime_classes : @metadata.RuntimeClassIndex,
  item : IndexedItem,
  dependencies : Array[DependencyEdge],
  seen : Map[String, Unit],
  known_type_keys : Map[String, Unit],
  runtime_helpers : Map[String, @metadata.TypeIdentity],
) -> Unit {
  let (class_index, variant_index) = match item.location {
    IndexedRuntimeClassMethod(class_index, variant_index, _, _) =>
      (class_index, variant_index)
    IndexedRuntimeClassInstanceMethod(class_index, variant_index) =>
      (class_index, variant_index)
    _ => return
  }
  let runtime_class = runtime_classes.classes[class_index]
  add_dependency(
    dependencies,
    seen,
    item.identity.canonical_key,
    type_item_key(runtime_class.identity),
    OwnerTypeDependency,
    "runtime class",
  )
  if item.location is IndexedRuntimeClassInstanceMethod(_, _) {
    match item.surface_abi {
      Some(mapping) =>
        add_dependency(
          dependencies,
          seen,
          item.identity.canonical_key,
          mapping.abi_target_key,
          InterfaceDependency,
          "instance ABI target",
        )
      None => ()
    }
    return
  }
  guard item.location
    is IndexedRuntimeClassMethod(_, _, factory_index, target_method_key) else {
    return
  }
  let exposure = runtime_class.variants[variant_index].factories[factory_index]
  match exposure.factory_type {
    Some(identity) => {
      let target_key = type_item_key(identity)
      let dependency_kind = if known_type_keys.contains(target_key) {
        FactoryDependency
      } else {
        runtime_helpers[target_key] = identity
        RuntimeHelperDependency
      }
      add_dependency(
        dependencies,
        seen,
        item.identity.canonical_key,
        target_key,
        dependency_kind,
        factory_kind_name(exposure.kind),
      )
    }
    None => ()
  }
  match target_method_key {
    Some(target_key) =>
      add_dependency(
        dependencies,
        seen,
        item.identity.canonical_key,
        target_key,
        FactoryDependency,
        "factory method",
      )
    None => ()
  }
}

///|
fn runtime_helper_item(
  key : String,
  identity : @metadata.TypeIdentity,
) -> IndexedItem {
  {
    identity: {
      canonical_key: key,
      namespace_name: identity.namespace_name(),
      type_name: public_type_name(identity),
      member_name: None,
      kind: DependencyOnlyTypeItem,
      source_file: "<runtime-helper>",
      source_table: "TypeRef",
      source_rid: 0,
    },
    public_scope: InternalApiScope,
    projected_member_name: None,
    naming_signature: "",
    naming_qualifiers: [],
    equivalence_key: None,
    surface_abi: None,
    location: IndexedRuntimeHelper(identity.serialized_name()),
    type_identity: identity,
    type_category: StructMetadataType,
    projection_eligible: false,
  }
}

///|
fn namespace_graph(
  items : ArrayView[IndexedItem],
  dependencies : ArrayView[DependencyEdge],
) -> (Array[String], Array[PackageEdge]) {
  let item_by_key : Map[String, IndexedItem] = Map([])
  let node_set : Map[String, Unit] = Map([])
  for item in items {
    item_by_key[item.identity.canonical_key] = item
    if !item.identity.namespace_name.is_empty() {
      node_set[namespace_package_path(item.identity.namespace_name)] = ()
    }
  }
  let edge_set : Map[String, Unit] = Map([])
  let edges : Array[PackageEdge] = []
  for dependency in dependencies {
    guard item_by_key.get(dependency.from_key) is Some(from_item) else {
      continue
    }
    guard item_by_key.get(dependency.to_key) is Some(to_item) else { continue }
    let from_package = namespace_package_path(from_item.identity.namespace_name)
    let to_package = namespace_package_path(to_item.identity.namespace_name)
    if !from_package.is_empty() && from_package != to_package {
      let key = "\{from_package}\u0000\{to_package}"
      if !edge_set.contains(key) {
        edge_set[key] = ()
        edges.push({ from_package, to_package, })
      }
    }
  }
  let nodes = node_set.keys().to_array()
  nodes.sort_by(stable_text_compare)
  edges.sort_by((left, right) => {
    let source_order = stable_text_compare(
      left.from_package,
      right.from_package,
    )
    if source_order != 0 {
      source_order
    } else {
      stable_text_compare(left.to_package, right.to_package)
    }
  })
  (nodes, edges)
}

///|
pub fn build_bindgen_index(
  universe : @metadata.ResolvedUniverse,
  profile_exclusions? : Map[String, String],
) -> BindgenIndex raise {
  let hierarchy = @metadata.build_type_hierarchy(universe)
  let attribute_index = @metadata.build_attribute_semantic_index(
    universe, hierarchy,
  )
  let runtime_classes = @metadata.build_runtime_class_index(
    universe, hierarchy, attribute_index,
  )
  let items : Array[IndexedItem] = []
  for entry in universe.types {
    items.push(type_identity_item(entry, universe, hierarchy))
  }
  for member_entry in universe.members {
    match indexed_member(member_entry, universe, hierarchy, attribute_index) {
      Some(item) => items.push(item)
      None => ()
    }
  }
  for
    item in indexed_runtime_class_instance_methods(
      runtime_classes, hierarchy, universe, attribute_index,
    ) {
    items.push(item)
  }
  for
    item in indexed_runtime_class_methods(
      runtime_classes, hierarchy, universe, attribute_index,
    ) {
    items.push(item)
  }
  validate_winrt_overload_groups(items)
  let known_type_keys : Map[String, Unit] = Map([])
  for item in items {
    if item.location is IndexedType(_, _) {
      known_type_keys[item.identity.canonical_key] = ()
    }
  }
  let runtime_helpers : Map[String, @metadata.TypeIdentity] = Map([])
  let dependencies : Array[DependencyEdge] = []
  let seen : Map[String, Unit] = Map([])
  for item in items {
    collect_type_dependencies(
      universe, hierarchy, item, dependencies, seen, known_type_keys, runtime_helpers,
    )
    collect_member_dependencies(
      universe, item, dependencies, seen, known_type_keys, runtime_helpers,
    )
    collect_runtime_class_method_dependencies(
      runtime_classes, item, dependencies, seen, known_type_keys, runtime_helpers,
    )
  }
  for key, identity in runtime_helpers {
    items.push(runtime_helper_item(key, identity))
  }
  items.sort_by((left, right) => {
    stable_text_compare(
      left.identity.canonical_key,
      right.identity.canonical_key,
    )
  })
  dependencies.sort_by((left, right) => {
    let from_order = stable_text_compare(left.from_key, right.from_key)
    if from_order != 0 {
      return from_order
    }
    let to_order = stable_text_compare(left.to_key, right.to_key)
    if to_order != 0 {
      return to_order
    }
    let kind_order = Compare::compare(left.kind, right.kind)
    if kind_order != 0 {
      kind_order
    } else {
      stable_text_compare(left.detail, right.detail)
    }
  })
  let (namespace_nodes, namespace_edges) = namespace_graph(items, dependencies)
  {
    items,
    dependencies,
    namespace_nodes,
    namespace_edges,
    profile_exclusions: profile_exclusions.unwrap_or(Map([])),
  }
}

///|
fn status_for_type(item : IndexedItem) -> ProjectionStatus {
  if !item.projection_eligible {
    EmittedRaw
  } else {
    match item.type_category {
      RuntimeClassMetadataType | StructMetadataType | EnumMetadataType =>
        EmittedRawAndConsumer
      _ => EmittedRaw
    }
  }
}

///|
fn status_for_method(
  profile : BindgenProfile,
  item : IndexedItem,
  universe : @metadata.ResolvedUniverse,
) -> ProjectionStatus {
  guard item.location is IndexedMethod(model_index, type_index, method_index) else {
    return ProjectionError("method item has a non-method location")
  }
  let method_model = universe.models[model_index].types[type_index].methods[method_index]
  match @metadata.classify_method_signature(method_model.signature) {
    VariadicRawOnly =>
      return NonCallable("variadic ABI is not supported by the native FFI")
    RequiredModifierRawOnly =>
      return NonCallable(
        "required signature modifier has no proven x64 ABI lowering",
      )
    DirectSignature => ()
  }
  match method_model.pinvoke {
    Some(info) => {
      if info.dll_name.to_lower() == "forceinline" {
        return NonCallable(
          "FORCEINLINE metadata has no dynamically loadable export symbol",
        )
      }
      let decision = classify_pinvoke(profile, info)
      if decision.included {
        EmittedRaw
      } else {
        ProfileExcluded(
          decision.reason.unwrap_or("excluded by desktop profile"),
          [],
        )
      }
    }
    None => EmittedRaw
  }
}

///|
fn dependencies_by_item(
  dependencies : ArrayView[DependencyEdge],
) -> Map[String, Array[DependencyEdge]] {
  let output : Map[String, Array[DependencyEdge]] = Map([])
  for edge in dependencies {
    match output.get(edge.from_key) {
      Some(edges) => edges.push(edge)
      None => output[edge.from_key] = [edge]
    }
  }
  output
}

///|
fn classify_item_status(
  profile : BindgenProfile,
  item : IndexedItem,
  universe : @metadata.ResolvedUniverse,
  dependencies : ArrayView[DependencyEdge],
  profile_exclusion? : String,
) -> ProjectionStatus {
  match profile_exclusion {
    Some(reason) => return ProfileExcluded(reason, dependencies.to_owned())
    None => ()
  }
  match item.location {
    IndexedType(_, _) => status_for_type(item)
    IndexedMethod(_, _, _) => {
      let status = status_for_method(profile, item, universe)
      match status {
        ProfileExcluded(reason, _) =>
          ProfileExcluded(reason, dependencies.to_owned())
        _ => status
      }
    }
    IndexedRuntimeClassMethod(_, _, _, _) => EmittedRawAndConsumer
    IndexedRuntimeClassInstanceMethod(_, _) => EmittedRaw
    IndexedRuntimeHelper(_) => EmittedRaw
    IndexedProperty(_, _, _) =>
      NonCallable("property metadata is represented by accessor methods")
    IndexedEvent(_, _, _) =>
      NonCallable("event metadata is represented by add/remove methods")
    IndexedField(_, _, _) => EmittedRaw
  }
}

///|
fn owner_by_namespace(
  index : BindgenIndex,
  profile : BindgenProfile,
) -> Map[String, String] raise BindgenError {
  let output : Map[String, String] = Map([])
  let identities_by_namespace : Map[String, Array[String]] = Map([])
  for item in index.items {
    let namespace_package = namespace_package_path(item.identity.namespace_name)
    match identities_by_namespace.get(namespace_package) {
      Some(identities) => identities.push(item.identity.canonical_key)
      None =>
        identities_by_namespace[namespace_package] = [
          item.identity.canonical_key,
        ]
    }
  }
  for
    members in strongly_connected_components(
      index.namespace_nodes,
      index.namespace_edges,
    ) {
    let identities : Array[String] = []
    for namespace_package in members {
      match identities_by_namespace.get(namespace_package) {
        Some(namespace_identities) =>
          for identity in namespace_identities {
            identities.push(identity)
          }
        None => ()
      }
    }
    identities.sort_by(stable_text_compare)
    let digest = stable_hash(
      "schema=\{bindgen_schema_version}\n" +
      "profile=\{profile.stable_name()}\n" +
      identities.join("\n"),
      length=16,
    )
    let owner_package = "scc/\{digest}"
    for namespace_package in members {
      output[namespace_package] = owner_package
    }
  }
  output
}

///|
fn explicitly_excluded_keys(
  eligible : ArrayView[ItemIdentity],
  excludes : ArrayView[String],
) -> Array[String] raise BindgenError {
  if excludes.is_empty() {
    return []
  }
  let all_keys = apply_selectors(eligible, ["all"], [])
  let retained = apply_selectors(eligible, ["all"], excludes)
  let retained_set : Map[String, Unit] = Map([])
  for key in retained {
    retained_set[key] = ()
  }
  [
    for key in all_keys if !retained_set.contains(key) => key
  ]
}

///|
fn indexed_item_public_name(item : IndexedItem) -> String {
  match item.projected_member_name {
    Some(member_name) => stable_lower_snake(member_name)
    None =>
      match item.identity.member_name {
        Some(member_name) => {
          let normalized = stable_lower_snake(member_name)
          if item.identity.kind == Win32ConstantItem &&
            item.type_category == EnumMetadataType {
            let owner_prefix = stable_lower_snake(
                item.type_identity.metadata_name(),
              ) +
              "_"
            if normalized.has_prefix(owner_prefix) &&
              normalized.length() > owner_prefix.length() {
              stable_lower_snake(normalized[owner_prefix.length():].to_owned())
            } else {
              normalized
            }
          } else {
            normalized
          }
        }
        None => stable_upper_camel(item.identity.type_name)
      }
  }
}

///|
pub fn project_index(
  index : BindgenIndex,
  universe : @metadata.ResolvedUniverse,
  filters : ArrayView[String],
  excludes : ArrayView[String],
  profile : BindgenProfile,
) -> Array[ProjectedItem] raise {
  let eligible = [
    for item in index.items if item.projection_eligible => item.identity
  ]
  let roots = apply_selectors(eligible, filters, excludes)
  if roots.is_empty() {
    return bindgen_fail("selectors leave no projection-eligible items")
  }
  let excluded = explicitly_excluded_keys(eligible, excludes)
  let all_keys = [ for item in index.items => item.identity.canonical_key ]
  let closure = build_dependency_closure(
    all_keys,
    index.dependencies,
    roots,
    excluded,
  )
  let included : Map[String, Unit] = Map([])
  for key in closure.keys {
    included[key] = ()
  }
  let owners = owner_by_namespace(index, profile)
  let dependencies_by_item = dependencies_by_item(index.dependencies)
  let output : Array[ProjectedItem] = []
  for item in index.items {
    if !included.contains(item.identity.canonical_key) {
      continue
    }
    let facade_package = namespace_package_path(item.identity.namespace_name)
    let public_name = indexed_item_public_name(item)
    let item_edges = dependencies_by_item
      .get(item.identity.canonical_key)
      .unwrap_or([])
    let status = match
      index.profile_exclusions.get(item.identity.canonical_key) {
      Some(reason) =>
        classify_item_status(
          profile,
          item,
          universe,
          item_edges,
          profile_exclusion=reason,
        )
      None => classify_item_status(profile, item, universe, item_edges)
    }
    output.push({
      identity: item.identity,
      type_identity: item.type_identity,
      public_scope: item.public_scope,
      status,
      dependencies: item_edges.copy(),
      raw_signature: None,
      safe_signature: None,
      consumer_signature: match item.identity.kind {
        WinRtClassMethodItem => Some("winrt-class-method")
        Win32TypeItem
        | WinRtTypeItem
        | WinRtRuntimeClassItem
        | WinRtDelegateItem
        | DependencyOnlyTypeItem =>
          if status_for_type(item) is EmittedRawAndConsumer {
            Some("type-projection")
          } else {
            None
          }
        _ => None
      },
      naming_signature: item.naming_signature,
      naming_qualifiers: item.naming_qualifiers.copy(),
      equivalence_key: item.equivalence_key,
      public_package: if item.public_scope != InternalApiScope {
        Some(facade_package)
      } else {
        None
      },
      public_name: if item.public_scope != InternalApiScope {
        Some(public_name)
      } else {
        None
      },
      owner_package: owners.get(facade_package),
    })
  }
  output
}
