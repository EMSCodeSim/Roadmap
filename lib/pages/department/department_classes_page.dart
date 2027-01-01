import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:go_router/go_router.dart';
import 'package:flutter/foundation.dart';

import 'package:firepath/nav.dart';
import 'package:firepath/state/app_mode_controller.dart';
import 'package:firepath/state/department_inbox_controller.dart';

import 'package:firepath/services/responder_roadmap_api.dart';
import 'package:firepath/services/training_sheet_result.dart';
import 'package:firepath/services/training_sheet_resume_store.dart';
import 'package:firepath/services/training_sheet_skill_draft_store.dart';
import 'package:firepath/services/pdf_text_sanitizer.dart';
import 'package:firepath/services/theme.dart';
import 'package:firepath/services/training_time_calculator.dart';
import 'package:firepath/utils/training_record_format.dart';
import 'package:firepath/pages/department/class_task_book_link_card.dart';
import 'package:firepath/widgets/training_sheet/training_sheet_cards.dart';

String _trainingTemplateSummary(DepartmentTrainingSheetTemplate template) {
  final rosterFields = template.customFields
      .where((field) => field['appliesTo'] == 'ROSTER')
      .map((field) => field['label']?.toString() ?? 'Roster field')
      .toList(growable: false);
  final resultFields = template.customFields
      .where((field) => field['appliesTo'] != 'ROSTER')
      .map((field) => field['label']?.toString() ?? 'Result field')
      .toList(growable: false);
  final setup = <String>[
    if (template.checklistVersionId.isNotEmpty) 'Skills checklist',
    if (template.gradingConfig['writtenTestEnabled'] == true) 'Written test',
    if (template.gradingConfig['ccfEnabled'] == true) 'CCF score',
    if (rosterFields.isNotEmpty) 'Roster fields: ${rosterFields.join(', ')}',
    if (resultFields.isNotEmpty) 'Result fields: ${resultFields.join(', ')}',
    if (template.ceCredits.isNotEmpty)
      'CE: ${template.ceCredits.map((credit) => '${credit['category']} ${credit['hours']} hr').join(', ')}',
    if (template.creditHours > 0) '${template.creditHours} training hr',
    if (template.selfRegistration) 'QR roster',
  ];
  return [
    if (template.defaultTitle.trim().isNotEmpty) template.defaultTitle.trim(),
    template.trainingCategory.replaceAll('_', ' '),
    ...setup,
  ].join(' · ');
}

List<DepartmentTrainingSheetTemplate> _trainingSheetChecklistTemplates(
  List<DepartmentTrainingSheetTemplate> templates,
) {
  final seenChecklistIds = <String>{};
  return templates
      .where((template) =>
          template.checklistVersionId.isNotEmpty &&
          seenChecklistIds.add(template.checklistVersionId))
      .toList(growable: false);
}


String _trainingComponentSummary(DepartmentTrainingSheetComponentTemplate component) {
  final data = component.data;
  if (component.kind == 'EMS_CE_LIST') {
    final credits = data['ceCredits'] as List? ?? const [];
    return credits.whereType<Map>().map((credit) =>
      '${credit['category']} ${credit['hours']} hr').join(' · ');
  }
  final config = data['gradingConfig'] is Map
      ? Map<String, dynamic>.from(data['gradingConfig'] as Map)
      : <String, dynamic>{};
  final fields = data['customFields'] is List
      ? (data['customFields'] as List).whereType<Map>()
          .map((field) => field['label']?.toString() ?? '')
          .where((label) => label.isNotEmpty)
          .toList(growable: false)
      : const <String>[];
  return [
    if (config['writtenTestEnabled'] == true) 'Written test',
    if (config['ccfEnabled'] == true) 'CCF score',
    ...fields,
  ].join(' · ');
}

class _TrainingTemplateChoice {
  const _TrainingTemplateChoice(this.template);

  /// Null here is an explicit blank sheet. A null choice is cancellation.
  final DepartmentTrainingSheetTemplate? template;
}

class DepartmentClassesPage extends StatefulWidget {
  const DepartmentClassesPage({super.key, this.openCreateTraining = false, this.api});
  final bool openCreateTraining;
  final ResponderRoadmapApi? api;
  @override
  State<DepartmentClassesPage> createState() => _DepartmentClassesPageState();
}

class _DepartmentClassesPageState extends State<DepartmentClassesPage> {
  late final _api = widget.api ?? ResponderRoadmapApi();
  List<DepartmentClassSummary>? _classes;
  DepartmentClassSetup? _setup;
  String? _error;
  bool _initialCreateOpened = false;

  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final rows = await _api.listClasses();
      DepartmentClassSetup? setup;
      try { setup = await _api.getClassSetup(); } catch (_) {}
      if (!mounted) return;
      setState(() { _classes = rows; _setup = setup; _error = null; });
      if (widget.openCreateTraining && setup != null && !_initialCreateOpened) {
        _initialCreateOpened = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _createTraining();
        });
      }
    } catch (e) {
      if (mounted) setState(() { _classes = const []; _error = e.toString(); });
    }
  }

  Future<void> _createTraining() async {
    final setup = _setup;
    final mode = context.read<AppModeController>();
    if (setup == null || !(mode.isInstructor || mode.isAdmin)) return;
    var templates = const <DepartmentTrainingSheetTemplate>[];
    var components = const <DepartmentTrainingSheetComponentTemplate>[];
    var templatesUnavailable = false;
    try {
      templates = await _api.listTrainingSheetTemplates();
    } catch (_) {
      templatesUnavailable = true;
    }
    try {
      components = await _api.listTrainingSheetComponents();
    } catch (_) {
      // Blank sheets still work if reusable components cannot load.
    }
    if (!mounted) return;
    String category = '';
    final choice = await showModalBottomSheet<_TrainingTemplateChoice>(
      context: context, useSafeArea: true, isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(builder: (sheetContext, update) =>
        SafeArea(child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text('1. Choose training topic', style: Theme.of(sheetContext).textTheme.titleLarge)),
              TextButton.icon(onPressed: () => Navigator.of(sheetContext).pop(), icon: const Icon(Icons.close_rounded), label: const Text('Cancel')),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: category,
              decoration: const InputDecoration(labelText: 'Topic'),
              items: const [
                DropdownMenuItem(value: '', child: Text('All categories')),
                DropdownMenuItem(value: 'EMS', child: Text('EMS')),
                DropdownMenuItem(value: 'CPR', child: Text('CPR')),
                DropdownMenuItem(value: 'FIRE', child: Text('Fire')),
                DropdownMenuItem(value: 'HAZMAT', child: Text('HazMat')),
                DropdownMenuItem(value: 'DRIVER', child: Text('Driver Operator')),
                DropdownMenuItem(value: 'FACILITY', child: Text('Facility')),
                DropdownMenuItem(value: 'OFFICER', child: Text('Officer')),
                DropdownMenuItem(value: 'OTHER', child: Text('Other')),
              ],
              onChanged: (value) => update(() => category = value ?? ''),
            ),
            const SizedBox(height: 12),
            Text('2. Choose department template', style: Theme.of(sheetContext).textTheme.titleMedium),
            SizedBox(height: 300, child: ListView(children: [
              if (templatesUnavailable) const Padding(padding: EdgeInsets.all(12), child: Text('Templates could not be loaded. Start blank or cancel and try again.')),
              if (!templatesUnavailable && templates.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No saved department templates yet. Starter examples on the web dashboard must be reviewed and saved to your department before they appear here. You can still create a blank Training Sheet.')),
              if (templates.isNotEmpty && !templates.any((t) => category.isEmpty || t.topic == category)) const Padding(padding: EdgeInsets.all(12), child: Text('No saved templates match this topic. Select All categories or start a blank Training Sheet.')),
              ListTile(leading: const Icon(Icons.note_add_outlined), title: const Text('Blank Training Sheet'), onTap: () => Navigator.of(sheetContext).pop(const _TrainingTemplateChoice(null))),
              ...templates.where((t) => category.isEmpty || t.topic == category).map((t) =>
                ListTile(leading: const Icon(Icons.copy_all_outlined), title: Text(t.name),
                  subtitle: Text(_trainingTemplateSummary(t), maxLines: 6),
                  onTap: () => Navigator.of(sheetContext).pop(_TrainingTemplateChoice(t)))),
            ])),
          ]),
        )),
      ),
    );
    if (!mounted || choice == null) return;
    final created = await showModalBottomSheet<String>(context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => _CreateTrainingSheet(api: _api, setup: setup, templates: templates, template: choice.template, components: components));
    if (created != null && mounted) {
      // Open the new class immediately. The detail route uses qr=1 to display
      // the live QR and Print QR Code actions as soon as the class loads.
      await context.push('${AppRoutes.departmentTrainingSheets}/$created?qr=1');
      if (mounted) await _load();
    }
  }


  Future<void> _configureAgency() async {
    try {
      final current=await _api.getDepartmentConfiguration();
      if(!mounted)return;
      final selected=await showModalBottomSheet<String>(
        context:context,useSafeArea:true,
        builder:(context)=>Padding(
          padding:const EdgeInsets.all(20),
          child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('Department setup',style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w900)),
            const SizedBox(height:6),const Text('Choose a starting preset. Existing custom capabilities are preserved and everything remains editable.'),
            const SizedBox(height:14),
            for(final item in const [('FIRE','Fire'),('EMS','EMS'),('FIRE_EMS','Fire & EMS')])
              ListTile(title:Text(item.$2),trailing:current.agencyType==item.$1?const Icon(Icons.check_circle):const Icon(Icons.chevron_right),onTap:()=>context.pop(item.$1)),
          ]),
        ),
      );
      if(selected==null||!mounted)return;
      const defaults={
        'FIRE':['STRUCTURAL_FIRE','DRIVER_OPERATOR'],
        'EMS':['EMS_BLS','EMS_ALS'],
        'FIRE_EMS':['STRUCTURAL_FIRE','DRIVER_OPERATOR','EMS_BLS','EMS_ALS'],
      };
      final merged=<String>{...current.operationalCapabilities,...(defaults[selected]??const[])};
      await _api.updateDepartmentConfiguration(agencyType:selected,operationalCapabilities:merged.toList(),customCapabilities:current.customCapabilities);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Department preset updated. Existing capabilities were preserved.')));
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
  }

  Future<void> _manageTemplates() async {
    final setup=_setup; if(setup==null)return;
    await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>_TrainingSheetTemplatesPage(api:_api,setup:setup,canManage:context.read<AppModeController>().isAdmin)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Training Sheets'), actions: [if (context.watch<AppModeController>().isAdmin) IconButton(tooltip:'Department setup',onPressed:_configureAgency,icon:const Icon(Icons.tune_rounded)), if (_setup != null) IconButton(tooltip: 'Browse Training Sheet templates', onPressed: _manageTemplates, icon: const Icon(Icons.library_books_outlined)), if ((context.watch<AppModeController>().isInstructor || context.watch<AppModeController>().isAdmin) && _setup != null) IconButton(tooltip: 'Create Training Sheet', onPressed: _createTraining, icon: const Icon(Icons.add_rounded))]),
    body: _classes == null ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Training Sheets', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 6), Text((context.watch<AppModeController>().isInstructor || context.watch<AppModeController>().isAdmin) ? 'Run the full field workflow here: create Training Sheet → QR/roster → attendance & skills → review → instructor approval. RMS entry remains a separate department-record step.' : 'Your assigned rosters and skill checklists.'),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        if (_classes!.any((row) => row.status != 'COMPLETE')) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('Needs Attention', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900))),
                  Text('${_classes!.where((row) => row.status != 'COMPLETE').length}', style: const TextStyle(fontWeight: FontWeight.w900)),
                ]),
                const SizedBox(height: 2),
                Text('Needs Attention means it’s not finished yet or needs a next step (review, approval, or RMS entry).', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ..._classes!.where((row) => row.status != 'COMPLETE').take(2).map((row) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.groups_2_outlined),
                  title: Text(row.title),
                  subtitle: Text('${row.completeCount} of ${row.rosterCount} complete · ${row.status}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DepartmentClassDetailPage(classId: row.id))),
                )),
              ]),
            ),
          ),
        ],
        if ((context.watch<AppModeController>().isInstructor || context.watch<AppModeController>().isAdmin) && _setup != null) ...[const SizedBox(height: 14), FilledButton.icon(onPressed: _createTraining, icon: const Icon(Icons.add_rounded), label: const Text('Create Training Sheet'))],
        const SizedBox(height: 16),
        if (_classes!.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(20), child: Text('No classes are assigned to you yet. Classes you create, teach, or proctor will appear here.'))),
        ..._classes!.map((row) => Card(child: ListTile(
          contentPadding: const EdgeInsets.all(14), leading: const Icon(Icons.fact_check_outlined), title: Text(row.title, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${row.checklistTitle}\n${row.completeCount} of ${row.rosterCount} students complete · ${row.status}'), isThreeLine: true,
          trailing: const Icon(Icons.chevron_right_rounded), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DepartmentClassDetailPage(classId: row.id))),
        ))),
      ]),
    ),
  );
}



class _TrainingSheetTemplatesPage extends StatefulWidget {
  const _TrainingSheetTemplatesPage({required this.api,required this.setup,required this.canManage});
  final ResponderRoadmapApi api; final DepartmentClassSetup setup; final bool canManage;
  @override State<_TrainingSheetTemplatesPage> createState()=>_TrainingSheetTemplatesPageState();
}
class _TrainingSheetTemplatesPageState extends State<_TrainingSheetTemplatesPage>{
  List<DepartmentTrainingSheetTemplate>? rows; String? error;
  @override void initState(){super.initState();load();}
  Future<void> load()async{try{final v=await widget.api.listTrainingSheetTemplates();if(mounted)setState((){rows=v;error=null;});}catch(e){if(mounted)setState((){rows=[];error=e.toString();});}}
  Future<void> add()async{
    final name=TextEditingController(),title=TextEditingController(),hours=TextEditingController(),location=TextEditingController(),notes=TextEditingController();
    String category='COMPANY',checklist=''; bool qr=true;
    final ok=await showDialog<bool>(context:context,builder:(context)=>StatefulBuilder(builder:(context,setLocal)=>AlertDialog(
      title:const Text('New Training Sheet Template'),scrollable:true,content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,decoration:const InputDecoration(labelText:'Template name *')),
        const SizedBox(height:10),TextField(controller:title,decoration:const InputDecoration(labelText:'Default training title')),
        const SizedBox(height:10),DropdownButtonFormField<String>(initialValue:category,decoration:const InputDecoration(labelText:'Category'),items:const ['COMPANY','EMS','FACILITY','DRIVER','HAZMAT','OFFICER','OTHER'].map((v)=>DropdownMenuItem(value:v,child:Text(v.replaceAll('_',' ')))).toList(),onChanged:(v)=>setLocal(()=>category=v??'COMPANY')),
        const SizedBox(height:10),DropdownButtonFormField<String>(initialValue:checklist,decoration:const InputDecoration(labelText:'Checklist'),items:[const DropdownMenuItem(value:'',child:Text('Attendance only')),..._trainingSheetChecklistTemplates(rows ?? const []).map((template)=>DropdownMenuItem(value:template.checklistVersionId,child:Text(template.name)))],onChanged:(v)=>setLocal(()=>checklist=v??'')),
        const SizedBox(height:10),TextField(controller:hours,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Default hours')),
        const SizedBox(height:10),TextField(controller:location,decoration:const InputDecoration(labelText:'Default location')),
        const SizedBox(height:10),TextField(controller:notes,maxLines:3,decoration:const InputDecoration(labelText:'Default notes')),
        SwitchListTile(contentPadding:EdgeInsets.zero,value:qr,onChanged:(v)=>setLocal(()=>qr=v),title:const Text('QR self-registration')),
      ]),actions:[TextButton(onPressed:()=>context.pop(false),child:const Text('Cancel')),FilledButton(onPressed:()=>context.pop(true),child:const Text('Save Template'))])));
    if(ok!=true||name.text.trim().isEmpty)return;
    try{await widget.api.createTrainingSheetTemplate(name:name.text,defaultTitle:title.text,trainingCategory:category,creditHours:double.tryParse(hours.text)??0,checklistVersionId:checklist,location:location.text,notes:notes.text,requiredFields:widget.setup.requiredFields,selfRegistration:qr);await load();}catch(e){if(mounted)setState(()=>error=e.toString());}
  }
  Future<void> archive(DepartmentTrainingSheetTemplate t)async{final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Archive template?'),content:Text('Archive "${t.name}"? Existing training records are not affected.'),actions:[TextButton(onPressed:()=>c.pop(false),child:const Text('Cancel')),FilledButton(onPressed:()=>c.pop(true),child:const Text('Archive'))]))??false;if(!ok)return;try{await widget.api.archiveTrainingSheetTemplate(t.id);await load();}catch(e){if(mounted)setState(()=>error=e.toString());}}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Training Sheet Templates')),floatingActionButton:widget.canManage ? FloatingActionButton.extended(onPressed:add,icon:const Icon(Icons.add),label:const Text('New Template')) : null,body:rows==null?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Saved department templates are shared between the web dashboard and this app. Starter examples on the web must first be saved as department templates. Attendance, results and signatures are never copied from a template.'),
    if(error!=null)Padding(padding:const EdgeInsets.only(top:10),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
    const SizedBox(height:12),
    if(rows!.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(18),child:Text('No saved department templates yet. An administrator can review starter examples in the web Training Sheet Template Library and save them to the department. Pull down to refresh after saving.'))),
    ...rows!.map((t)=>Card(child:ListTile(leading:const Icon(Icons.description_outlined),title:Text(t.name,style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text([t.defaultTitle,t.trainingCategory.replaceAll('_',' '),if(t.creditHours>0)'${t.creditHours} hr'].where((v)=>v.isNotEmpty).join(' · ')),trailing:widget.canManage ? PopupMenuButton<String>(onSelected:(v){if(v=='archive')archive(t);},itemBuilder:(_)=>const [PopupMenuItem(value:'archive',child:Text('Archive'))]) : null))),
  ])));
}

class _CreateTrainingSheet extends StatefulWidget {
  const _CreateTrainingSheet({required this.api, required this.setup, required this.templates, required this.components, this.template});
  final ResponderRoadmapApi api;
  final DepartmentClassSetup setup;
  final List<DepartmentTrainingSheetTemplate> templates;
  final List<DepartmentTrainingSheetComponentTemplate> components;
  final DepartmentTrainingSheetTemplate? template;
  @override State<_CreateTrainingSheet> createState() => _CreateTrainingSheetState();
}

class _CreateTrainingSheetState extends State<_CreateTrainingSheet> {
  final title = TextEditingController(), location = TextEditingController(), notes = TextEditingController(), hours = TextEditingController();
  bool busy = false, qr = true, advanced = false; String? error; DateTime startTime = DateTime.now(); String category = 'COMPANY'; String checklist = ''; String gradingComponentId = ''; String ceComponentId = ''; final Set<String> selectedMembers = <String>{}; final Map<String, String> stationProctors = <String, String>{};
  bool _dirty = false;
  bool get _isEmsCe => widget.template?.ceCredits.isNotEmpty == true;

  void _markDirty() {
    if (_dirty) return;
    setState(() => _dirty = true);
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard draft Training Sheet?'),
        content: const Text('You have entered information. If you leave now, it will not be saved.'),
        actions: [
          TextButton(onPressed: () => dialogContext.pop(false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => dialogContext.pop(true), child: const Text('Discard')),
        ],
      ),
    );
    return approved ?? false;
  }
  @override void initState() {
    super.initState();
    final t=widget.template;
    if(t!=null){
      title.text=_isEmsCe ? '' : t.defaultTitle; location.text=t.location; notes.text=t.notes;
      hours.text=t.creditHours > 0 ? t.creditHours.toString() : '';
      category=t.trainingCategory; checklist=t.checklistVersionId; qr=t.selfRegistration;
    }
    title.addListener(_markDirty);
    location.addListener(_markDirty);
    notes.addListener(_markDirty);
    hours.addListener(_markDirty);
  }
  @override void dispose(){ title.dispose(); location.dispose(); notes.dispose(); hours.dispose(); super.dispose(); }

  Future<TimeOfDay?> _pickTimeDigital(BuildContext context, TimeOfDay initial) => showTimePicker(
    context: context,
    initialTime: initial,
    initialEntryMode: TimePickerEntryMode.inputOnly,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(alwaysUse24HourFormat: media.alwaysUse24HourFormat),
        child: child ?? const SizedBox.shrink(),
      );
    },
  );
  Future<void> save() async {
    if(title.text.trim().isEmpty){setState(()=>error='Training title is required.'); return;}
    if(!qr && selectedMembers.isEmpty){setState(()=>error='Choose roster members or enable QR sign-in.');return;}
    final enteredHours = double.tryParse(hours.text.trim()) ?? 0;
    final h = TrainingTimeCalculator.quarterHoursFromMinutes(
      (enteredHours * 60).round(),
    );
    final mode=context.read<AppModeController>();
    final me=widget.setup.proctors.where((p)=>(p['userId']?.toString()??'')==mode.departmentLink?.userId).toList();
    final defaults=widget.template?.proctorUserIds.where((id)=>widget.setup.proctors.any((p)=>p['userId']?.toString()==id)).toList() ?? const <String>[];
    final proctors=defaults.isNotEmpty ? defaults : me.map((p)=>p['userId'].toString()).toList();
    if(proctors.isEmpty){setState(()=>error='Choose an approved proctor before starting this training.'); return;}
    setState((){busy=true;error=null;});
    try {
      final stations = stationProctors.entries.map((entry) => <String, String>{'checklistVersionId': entry.key, 'title': _trainingSheetChecklistTemplates(widget.templates).firstWhere((template) => template.checklistVersionId == entry.key).name, 'proctorUserId': entry.value}).toList(growable:false);
      final created = await widget.api.createTrainingSheet(title:title.text, startsAt:startTime.toUtc().toIso8601String(), trainingCategory:category, classType:widget.template?.classType ?? 'GENERAL', checklistVersionId:checklist, trainingSheetTemplateId:widget.template?.id ?? '', gradingComponentId:gradingComponentId, ceComponentId:ceComponentId, creditHours:h, location:location.text, notes:notes.text, proctorUserIds:proctors, membershipIds:selectedMembers.toList(), selfRegistration:qr, stations:stations);
      if (mounted) {
        setState(() => _dirty = false);
        context.pop(created.id);
      }
    } catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(
    canPop: !_dirty,
    onPopInvoked: (didPop) async {
      if (didPop) return;
      final discard = await _confirmDiscard();
      if (!discard || !mounted) return;
      setState(() => _dirty = false);
      context.pop();
    },
    child: Padding(
      padding: EdgeInsets.fromLTRB(20,16,20,MediaQuery.viewInsetsOf(context).bottom+24),
      child: SingleChildScrollView(child: Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children: [
        Expanded(child: Text(widget.template==null?'Blank Training Sheet':'From Template · ${widget.template!.name}',style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w900))),
        TextButton.icon(
          onPressed: busy ? null : () async {
            final discard = await _confirmDiscard();
            if (!discard || !mounted) return;
            setState(() => _dirty = false);
            context.pop();
          },
          icon: const Icon(Icons.close_rounded),
          label: const Text('Cancel'),
        ),
      ]),
      const SizedBox(height:6), const Text('Create the class quickly, then collect student results and finish RMS documentation after training.'),
      if (widget.template != null) ...[
        const SizedBox(height: 12),
        Card(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: const Text('Class setup from template'),
            subtitle: Text(_trainingTemplateSummary(widget.template!)),
          ),
        ),
      ],
      if(error!=null)...[const SizedBox(height:10),Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))],
      const SizedBox(height:16),TextField(controller:title,decoration:const InputDecoration(labelText:'Training title *')),
      const SizedBox(height:12),DropdownButtonFormField<String>(key: ValueKey('training-category-$category'),initialValue:category,decoration:const InputDecoration(labelText:'Training category'),items:const [
        DropdownMenuItem(value:'COMPANY',child:Text('Fire / Company')),
        DropdownMenuItem(value:'EMS',child:Text('EMS')),
        DropdownMenuItem(value:'HAZMAT',child:Text('HazMat')),
        DropdownMenuItem(value:'DRIVER',child:Text('Driver Operator')),
        DropdownMenuItem(value:'FACILITY',child:Text('Facility')),
        DropdownMenuItem(value:'OFFICER',child:Text('Officer')),
        DropdownMenuItem(value:'OTHER',child:Text('Other / Rescue')),
      ],onChanged:(v){setState(()=>category=v??'COMPANY');_markDirty();}),
      const SizedBox(height:12),DropdownButtonFormField<String>(initialValue:checklist,decoration:const InputDecoration(labelText:'Skills checklist (optional)'),items:[const DropdownMenuItem(value:'',child:Text('Attendance only')),..._trainingSheetChecklistTemplates(widget.templates).map((template)=>DropdownMenuItem(value:template.checklistVersionId,child:Text(template.name)))],onChanged:(v){setState(()=>checklist=v??'');_markDirty();}),
      const SizedBox(height:12),
      TextField(
        controller: location,
        decoration: const InputDecoration(
          labelText: 'Station / facility (optional)',
          hintText: 'Station 181',
        ),
      ),
      if (widget.components.isNotEmpty) ...[
        const SizedBox(height:14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Saved instructor components', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height:4),
              const Text('Optional: override the grading or EMS CE settings included in the selected class package.'),
              const SizedBox(height:10),
              DropdownButtonFormField<String>(
                initialValue: gradingComponentId,
                decoration: const InputDecoration(labelText: 'Grading system (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Use class package / default')),
                  ...widget.components.where((component) => component.kind == 'GRADING').map((component) =>
                    DropdownMenuItem(value: component.id, child: Text(
                      _trainingComponentSummary(component).isEmpty
                        ? component.name
                        : '${component.name} · ${_trainingComponentSummary(component)}',
                      maxLines: 4,
                    ))),
                ],
                onChanged: (value) {
                  setState(() => gradingComponentId = value ?? '');
                  _markDirty();
                },
              ),
              const SizedBox(height:8),
              DropdownButtonFormField<String>(
                initialValue: ceComponentId,
                decoration: const InputDecoration(labelText: 'EMS CE allocation (optional)'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Use class package / enter at closeout')),
                  ...widget.components.where((component) => component.kind == 'EMS_CE_LIST').map((component) =>
                    DropdownMenuItem(value: component.id, child: Text(
                      _trainingComponentSummary(component).isEmpty
                        ? component.name
                        : '${component.name} · ${_trainingComponentSummary(component)}',
                      maxLines: 4,
                    ))),
                ],
                onChanged: (value) {
                  setState(() {
                    ceComponentId = value ?? '';
                    if (ceComponentId.isNotEmpty) category = 'EMS';
                  });
                  _markDirty();
                },
              ),
            ]),
          ),
        ),
      ],
      if (advanced)
        ExpansionTile(
          title: Text('Multiple skill stations (${stationProctors.length})'),
          subtitle: const Text('Choose a checklist saved in a Training Sheet template and an authorized proctor.'),
          children: _trainingSheetChecklistTemplates(widget.templates).map<Widget>((item) {
            final id = item.checklistVersionId;
            final selected = stationProctors.containsKey(id);
            return Column(
              children: [
                CheckboxListTile(
                  dense: true,
                  title: Text(item.name),
                  subtitle: const Text('Checklist saved in a Training Sheet template'),
                  value: selected,
                  onChanged: (value) {
                    setState(() {
                      if (value == true) {
                        if (widget.setup.proctors.isNotEmpty) {
                          stationProctors[id] = widget.setup.proctors.first['userId']?.toString() ?? '';
                        }
                      } else {
                        stationProctors.remove(id);
                      }
                    });
                    _markDirty();
                  },
                ),
                if (selected)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButtonFormField<String>(
                      initialValue: stationProctors[id],
                      decoration: const InputDecoration(labelText: 'Assigned proctor'),
                      items: widget.setup.proctors.map((person) => DropdownMenuItem(
                        value: person['userId']?.toString() ?? '',
                        child: Text(person['name']?.toString() ?? 'Proctor'),
                      )).toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => stationProctors[id] = value);
                          _markDirty();
                        }
                      },
                    ),
                  ),
                const Divider(),
              ],
            );
          }).toList(),
        ),
      const SizedBox(height:12),

      OutlinedButton.icon(
        onPressed: () async {
          final day = await showDatePicker(context:context,initialDate:startTime,firstDate:DateTime(2020),lastDate:DateTime.now().add(const Duration(days:730)));
          if(day==null || !mounted)return;
          final time = await _pickTimeDigital(context, TimeOfDay.fromDateTime(startTime));
           if (time != null && mounted) {
             setState(() => startTime = DateTime(day.year, day.month, day.day, time.hour, time.minute));
             _markDirty();
           }
        },
        icon:const Icon(Icons.calendar_today_outlined),
         label:Text('Training date / start: ${startTime.toLocal()}'),
      ),
      const SizedBox(height:12),
      TextButton(onPressed:(){setState(()=>advanced=!advanced);_markDirty();},child:Text(advanced?'Hide optional details':'Show optional details')),
      const SizedBox(height:12),if(advanced) TextField(controller:hours,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Training hours (finish after teaching)')),
      const SizedBox(height:12),if(advanced) TextField(controller:notes,maxLines:3,decoration:const InputDecoration(labelText:'Optional preparation notes')),
      const SizedBox(height:8),SwitchListTile(contentPadding:EdgeInsets.zero,value:qr,onChanged:(v){setState(()=>qr=v);_markDirty();},title:const Text('Allow QR self-registration'),subtitle:const Text('Crew can scan in from their phones.')),
      const SizedBox(height:8),
      ExpansionTile(title:Text('Select department roster (${selectedMembers.length})'),children:[
        SizedBox(height:220,child:ListView(children:widget.setup.members.map((member){
          final id=member['id']?.toString()??'';
          return CheckboxListTile(
            dense:true,
            title:Text(member['name']?.toString()??'Member'),
            value:selectedMembers.contains(id),
            onChanged:id.isEmpty?null:(selected)=>setState((){
              if(selected==true){selectedMembers.add(id);}else{selectedMembers.remove(id);} _markDirty();
            }),
          );
        }).toList())),
      ]),
      const SizedBox(height:10),OutlinedButton.icon(
        onPressed: busy ? null : () async {
          final discard = await _confirmDiscard();
          if (!discard || !mounted) return;
          setState(() => _dirty = false);
          context.pop();
        },
        icon: const Icon(Icons.close_rounded),
        label: const Text('Cancel'),
      ),
      const SizedBox(height:14),FilledButton.icon(onPressed:busy?null:save,icon:busy?const SizedBox.square(dimension:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.play_arrow_rounded),label:Text(qr?'Create & Show QR':'Create Training Sheet')),
    ])),
    ),
  );
}

class DepartmentClassDetailPage extends StatefulWidget {
  final String classId;
  const DepartmentClassDetailPage({super.key, required this.classId, this.showQrOnOpen = false, this.showRosterOnOpen = false, this.api});
  final bool showRosterOnOpen;
  final ResponderRoadmapApi? api;
  final bool showQrOnOpen;
  @override
  State<DepartmentClassDetailPage> createState() => _DepartmentClassDetailPageState();
}

class _DepartmentClassDetailPageState extends State<DepartmentClassDetailPage> {
  late final _api = widget.api ?? ResponderRoadmapApi();
  DepartmentClassDetail? _detail;
  String? _studentId;
  String? _error;
  bool _busy = false;
  bool _openingReviewApproval = false;
  bool _showGrading = false;
  bool _showAdditionalDetails = false;
  bool _missingOnly = false;
  bool _selectAttendance = false;
  final Set<String> _selectedAttendanceIds = <String>{};
  final _memberEditorKey = GlobalKey();
  final _detailScrollController = ScrollController();
  final _rosterSectionKey = GlobalKey();
  // Drafts are kept per enrollment so switching roster members does not discard
  // unsent evaluations. Only explicit Submit sends results to the server.
  final Map<String, Map<String, String>> _draftSkillResults = {};
  final Map<String, Map<String, String>> _draftSkillNotes = {};
  final Map<String, Map<String, String?>> _draftSkillRevisions = {};
  final _draftStore = const TrainingSheetSkillDraftStore();
  String? _draftKey;
  bool _draftSaveFailed = false;
  bool _draftsLoaded = false;
  bool _draftLoading = false;
  bool get _canManage {
    final mode = context.read<AppModeController>();
    return mode.isInstructor || mode.isAdmin;
  }
  bool get _canProctor => _canManage || context.read<AppModeController>().isEvaluator;
  bool get _canManageRoster {
    final mode = context.read<AppModeController>();
    final userId = mode.departmentLink?.userId;
    return _canManage || (mode.isEvaluator && userId != null &&
        (_detail?.proctorUserIds.contains(userId) ?? false));
  }

  List<TrainingSheetSkillDraft> get _skillDrafts => [
    for (final member in _draftSkillResults.entries)
      for (final entry in member.value.entries)
        TrainingSheetSkillDraft(
          enrollmentId: member.key,
          requirementId: entry.key,
          result: entry.value,
          notes: _draftSkillNotes[member.key]?[entry.key] ?? '',
          expectedUpdatedAt: _draftSkillRevisions[member.key]?[entry.key],
        ),
  ];

  Future<void> _saveSkillDrafts() async {
    final key = _draftKey;
    try {
      final link = context.read<AppModeController?>()?.departmentLink;
      if (key == null || link == null || key != TrainingSheetSkillDraftStore.key(link.departmentId, link.userId, widget.classId)) {
        throw StateError('No verified draft session');
      }
      await _draftStore.save(key, _skillDrafts);
      if (mounted) setState(() => _draftSaveFailed = false);
    } catch (_) {
      if (mounted) setState(() => _draftSaveFailed = true);
    }
  }

  Future<void> _loadSkillDrafts(DepartmentClassDetail detail, AppModeController? mode, String? scope) async {
    if (_draftsLoaded || _draftLoading || const {'COMPLETE', 'CANCELLED'}.contains(detail.status) || scope == null) return;
    _draftLoading = true;
    try {
      final session = await _api.currentSession();
      final link = mode?.departmentLink;
      if (!mounted || link == null || session.departmentId != link.departmentId ||
          session.userId != link.userId || scope != TrainingSheetResumeStore.scopeFor(link) ||
          session.role != link.role ||
          !const {'EVALUATOR', 'INSTRUCTOR', 'TRAINING_OFFICER', 'DEPARTMENT_ADMINISTRATOR'}.contains(session.role)) return;
      final key = TrainingSheetSkillDraftStore.key(link.departmentId, link.userId, detail.id);
      final drafts = await _draftStore.load(key);
      if (!mounted || mode?.departmentLink == null ||
          scope != TrainingSheetResumeStore.scopeFor(mode!.departmentLink!)) return;
      setState(() {
        _draftKey = key;
        _draftsLoaded = true;
        for (final draft in drafts) {
          _draftSkillResults.putIfAbsent(draft.enrollmentId, () => {})[draft.requirementId] = draft.result;
          _draftSkillNotes.putIfAbsent(draft.enrollmentId, () => {})[draft.requirementId] = draft.notes;
          _draftSkillRevisions.putIfAbsent(draft.enrollmentId, () => {})[draft.requirementId] = draft.expectedUpdatedAt;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _draftSaveFailed = true);
    } finally {
      _draftLoading = false;
    }
  }

  Future<void> _discardSkillDrafts() async {
    final ok = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Discard unfinished skill selections?'),
      content: const Text('Only unsubmitted selections on this device will be removed. Official results and queued submissions are unchanged.'),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Discard selections'))],
    ));
    if (ok != true || !mounted) return;
    setState(() { _busy = true; _draftSkillResults.clear(); _draftSkillNotes.clear(); _draftSkillRevisions.clear(); });
    await _saveSkillDrafts();
    if (mounted) setState(() => _busy = false);
  }


  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() {
    _detailScrollController.dispose();
    super.dispose();
  }

  bool _initialQrShown = false;
  bool _initialRosterShown = false;
  Future<void> _load() async {
    final mode = context.read<AppModeController?>();
    final link = mode?.departmentLink;
    final scope = link == null ? null : TrainingSheetResumeStore.scopeFor(link);
    try {
      final detail = await _api.getClass(widget.classId);
      if (!mounted) return;
      await _loadSkillDrafts(detail, mode, scope);
      if (!mounted) return;
      _setDetail(detail);
      final current = mode?.departmentLink;
      if (scope != null && current != null &&
          scope == TrainingSheetResumeStore.scopeFor(current) &&
          (mode?.isInstructor == true || mode?.isAdmin == true) &&
          !(detail.status == 'COMPLETE' && detail.rmsStatus == 'RMS_ENTERED')) {
        unawaited(TrainingSheetResumeStore.remember(scope, detail.id));
      }
      if (widget.showRosterOnOpen && !_initialRosterShown &&
          (mode?.isInstructor == true || mode?.isAdmin == true)) {
        _initialRosterShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openAttendanceStep();
        });
      } else if (widget.showQrOnOpen && !_initialQrShown) {
        _initialQrShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showQr();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }
  void _setDetail(DepartmentClassDetail detail) { if (!mounted) return; setState(() { _detail = detail; _studentId = detail.roster.any((item) => item.id == _studentId) ? _studentId : (detail.roster.isEmpty ? null : detail.roster.first.id); _error = null; }); }

  List<String> _ceCategoriesForTemplate(DepartmentTrainingSheetTemplate template) {
    String categoryName(Map<String, dynamic> credit) =>
        (credit['category'] ?? credit['name'] ?? '').toString().trim();
    return template.ceCredits
        .map(categoryName)
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }
  DepartmentClassStudent? get _student { for (final item in _detail?.roster ?? const <DepartmentClassStudent>[]) { if (item.id == _studentId) return item; } return null; }

  bool _studentComplete(DepartmentClassDetail detail, DepartmentClassStudent student) {
    return student.attendance == 'PRESENT' && _missingFor(detail, student).isEmpty;
  }

  String _displayResult(DepartmentClassDetail detail, DepartmentClassStudent student) =>
      displayTrainingSheetResult(
        savedResult: student.finalResult,
        skillResults: student.results.map((result) => {'result': result.result}).toList(),
        customFields: detail.customFields,
        customValues: student.customValues,
        gradingConfig: detail.gradingConfig,
        writtenScore: student.writtenScore,
        ccfScore: student.ccfScore,
      );

  String _missingFor(DepartmentClassDetail detail, DepartmentClassStudent member) {
    if (member.attendance == 'REGISTERED') return 'Attendance not confirmed';
    if (member.attendance != 'PRESENT') return '';
    final missing = detail.sections.expand((section) => section.skills)
        .where((skill) => skill.required && !member.results.any(
          (result) => result.requirementId == skill.id &&
              const {'PASS', 'FAIL', 'NEEDS_REMEDIATION', 'NOT_APPLICABLE'}
                  .contains(result.result),
        )).toList();
    final issues = <String>[];
    if (missing.isNotEmpty) issues.add('${missing.length} required skill result(s) need recording');
    final config = detail.gradingConfig;
    final writtenThreshold = (config['writtenTestPassPercent'] as num?)?.toDouble();
    if (config['writtenTestEnabled'] == true && (member.writtenScore == null || (writtenThreshold != null && member.writtenScore! < writtenThreshold))) issues.add('written test score needed');
    final ccfThreshold = (config['ccfPassPercent'] as num?)?.toDouble();
    if (config['ccfEnabled'] == true && (member.ccfScore == null || (ccfThreshold != null && member.ccfScore! < ccfThreshold))) issues.add('CCF score needed');
    for (final field in detail.customFields.where((item) => item['required'] == true)) {
      final id = field['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final value = member.customValues[id];
      final isRequiredRosterCheckbox = field['appliesTo'] == 'ROSTER' &&
          field['type'] == 'CHECKBOX' && value != true;
      if (value == null || value == '' || isRequiredRosterCheckbox) {
        final label = field['label']?.toString() ?? 'Student result';
        issues.add('$label needed');
      }
    }
    return issues.join('; ');
  }

  Future<void> _confirmSelectedAttendance() async {
    final detail = _detail;
    if (detail == null || _busy || detail.status == 'COMPLETE') return;
    final selected = detail.roster.where((member) =>
      _selectedAttendanceIds.contains(member.id) && member.attendance == 'REGISTERED').toList();
    if (selected.isEmpty) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm selected attendance?'),
        content: Text('Mark ${selected.length} selected registered members PRESENT? Confirm each person physically attended. No skill results will be awarded.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm')),
        ],
      ),
    ) ?? false;
    if (!approved || !mounted) return;
    setState(() { _busy = true; _error = null; });
    var confirmed = 0;
    try {
      for (final member in selected) {
        final saved = await _api.updateClassStudentDurable(
          classId: detail.id, enrollmentId: member.id, attendance: 'PRESENT',
        );
        if (saved.queued) {
          if (mounted) {
            context.read<DepartmentInboxController>().submissionQueued();
            setState(() => _error = 'Sync pending for ${member.name}. Remaining selections were not submitted.');
          }
          break;
        }
        if (saved.detail != null) _setDetail(saved.detail!);
        confirmed++;
        _selectedAttendanceIds.remove(member.id);
      }
      if (mounted) {
        setState(() {
          if (_selectedAttendanceIds.isEmpty) _selectAttendance = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$confirmed of ${selected.length} attendance records confirmed on server.'),
        ));
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$confirmed confirmed; remaining selections retained: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRosterAttendance() async {
    final detail = _detail;
    if (detail == null || _busy || detail.status == 'COMPLETE') return;
    final pending = detail.roster.where((m) => m.attendance == 'REGISTERED').toList();
    if (pending.isEmpty) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm group attendance?'),
        content: Text('Mark ${pending.length} registered member(s) PRESENT? Only confirm people you have physically verified. Absent and excused members will not change. This does not record any skill passes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm attendance')),
        ],
      ),
    ) ?? false;
    if (!approved || !mounted) return;
    setState(() { _busy = true; _error = null; });
    var confirmed = 0;
    try {
      for (final member in pending) {
        final saved = await _api.updateClassStudentDurable(
          classId: detail.id, enrollmentId: member.id, attendance: 'PRESENT',
        );
        if (saved.queued) {
          if (mounted) {
            context.read<DepartmentInboxController>().submissionQueued();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Waiting to Sync — ${member.name} and remaining attendance need verification.')),
            );
          }
          break; // Never report queued attendance as server-confirmed.
        }
        if (saved.detail != null) _setDetail(saved.detail!);
        confirmed++;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$confirmed attendance record(s) confirmed on server. Check remaining members before closing.')),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Confirmed $confirmed record(s); remaining attendance requires attention: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _groupGrade() async {
    final detail = _detail;
    if (detail == null || _busy || detail.status == 'COMPLETE') return;
    final skills = detail.sections.expand((section) => section.skills).toList();
    final members = detail.roster.where((member) => member.attendance == 'PRESENT').toList();
    if (skills.isEmpty || members.isEmpty) {
      setState(() => _error = 'Confirm attendance and choose a skills checklist first.');
      return;
    }
    final selected = members.map((member) => member.id).toSet();
    final skillResults = <String, String>{};
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: .92,
          maxChildSize: .98,
          minChildSize: .65,
          builder: (_, controller) => SafeArea(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      'Grade skills',
                      style: Theme.of(sheetContext).textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(sheetContext, false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ]),
                Text(
                  'Choose students once, then grade the full checklist below.',
                  style: Theme.of(sheetContext).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: Text(
                      'Students · ${selected.length} selected',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () => update(() {
                      if (selected.length == members.length) {
                        selected.clear();
                      } else {
                        selected.addAll(members.map((member) => member.id));
                      }
                    }),
                    child: Text(
                      selected.length == members.length
                          ? 'Clear all'
                          : 'Select all',
                    ),
                  ),
                ]),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: members.map((member) {
                    final isSelected = selected.contains(member.id);
                    return FilterChip(
                    label: Text(
                      member.name,
                      style: TextStyle(
                        color: isSelected
                            ? Theme.of(sheetContext).colorScheme.onPrimary
                            : Theme.of(sheetContext).colorScheme.onSurface,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: isSelected,
                    onSelected: (checked) => update(() {
                      if (checked) {
                        selected.add(member.id);
                      } else {
                        selected.remove(member.id);
                      }
                    }),
                  );
                  }).toList(growable: false),
                ),
                const Divider(height: 32),
                Row(children: [
                  Expanded(
                    child: Text(
                      'Full checklist · ${skills.length} skills',
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => update(() {
                      for (final skill in skills) {
                        skillResults[skill.id] = 'PASS';
                      }
                    }),
                    icon: const Icon(Icons.done_all_rounded),
                    label: const Text('Pass all'),
                  ),
                ]),
                const SizedBox(height: 8),
                for (var index = 0; index < skills.length; index++)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${index + 1}. ${skills[index].title}',
                            style: Theme.of(sheetContext).textTheme.titleMedium,
                          ),
                          if (skills[index].description.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(skills[index].description),
                          ],
                          const SizedBox(height: 10),
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            emptySelectionAllowed: true,
                            segments: const [
                              ButtonSegment(
                                value: 'PASS',
                                label: Text('Pass'),
                                icon: Icon(Icons.check_rounded),
                              ),
                              ButtonSegment(
                                value: 'FAIL',
                                label: Text('Fail'),
                                icon: Icon(Icons.close_rounded),
                              ),
                            ],
                            selected: skillResults[skills[index].id] == null
                                ? const <String>{}
                                : {skillResults[skills[index].id]!},
                            onSelectionChanged: (values) => update(() {
                              if (values.isEmpty) {
                                skillResults.remove(skills[index].id);
                              } else {
                                skillResults[skills[index].id] = values.first;
                              }
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: selected.isEmpty || skillResults.isEmpty
                      ? null
                      : () => Navigator.pop(sheetContext, true),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    'Submit ${skillResults.length} skill${skillResults.length == 1 ? '' : 's'} '
                    'for ${selected.length} student${selected.length == 1 ? '' : 's'}',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || skillResults.isEmpty || !mounted) return;
    setState(() { _busy = true; _error = null; });
    var submitted = 0;
    var queued = false;
    try {
      for (final entry in skillResults.entries) {
        final batch = members
            .where((member) => selected.contains(member.id))
            .map((member) {
          final previous = member.results
              .where((item) => item.requirementId == entry.key)
              .firstOrNull;
          return <String, dynamic>{
            'enrollmentId': member.id,
            'result': entry.value,
            'notes': 'Group evaluation',
            'expectedUpdatedAt': previous?.updatedAt,
          };
        }).toList(growable: false);
        final saved = await _api.recordClassSkillBatchDurable(
          classId: detail.id,
          requirementId: entry.key,
          results: batch,
        );
        if (saved.detail != null) _setDetail(saved.detail!);
        submitted += batch.length;
        if (saved.queued) {
          queued = true;
          if (mounted) {
            context.read<DepartmentInboxController>().submissionQueued();
          }
        }
      }
      if (mounted) {
        if (queued) {
          setState(() => _error =
              'Some evaluations are waiting to sync. Check sync status before closing.');
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(
            queued
                ? '$submitted evaluations saved; some are waiting to sync'
                : '$submitted evaluations submitted',
          )),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = submitted == 0
            ? 'Unable to submit these group evaluations: $error'
            : '$submitted evaluations submitted; refresh before retrying the remainder: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCustomResults(DepartmentClassDetail detail, DepartmentClassStudent student) async {
    final fields = detail.customFields;
    final config = detail.gradingConfig;
    final configured = config.isNotEmpty;
    final showWritten = configured ? config['writtenTestEnabled'] == true : true;
    final showCcf = configured ? config['ccfEnabled'] == true : true;
    if (fields.isEmpty && !showWritten && !showCcf) return;
    final controllers = <String, TextEditingController>{};
    final writtenController = TextEditingController(text: student.writtenScore?.toString() ?? '');
    final ccfController = TextEditingController(text: student.ccfScore?.toString() ?? '');
    final values = Map<String, dynamic>.from(student.customValues);
    for (final field in fields) {
      final id = field['id']?.toString() ?? '';
      controllers[id] = TextEditingController(text: values[id]?.toString() ?? '');
    }
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (dialogContext, update) => AlertDialog(
        title: Text('${student.name} — Student results'),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (showWritten) TextField(controller: writtenController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Written test score (%)${config['writtenTestPassPercent'] != null ? ' · pass ≥${config['writtenTestPassPercent']}%' : ''}')),
          if (showCcf) TextField(controller: ccfController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'CCF score (%)${config['ccfPassPercent'] != null ? ' · pass ≥${config['ccfPassPercent']}%' : ''}')),
          for (final field in fields) ...[
            const SizedBox(height: 10),
            if (field['type'] == 'CHECKBOX')
              CheckboxListTile(title: Text(field['label']?.toString() ?? 'Check'),
                value: values[field['id']] == true,
                onChanged: (value) => update(() => values[field['id'].toString()] = value == true))
            else if (field['type'] == 'PASS_FAIL')
              DropdownButtonFormField<String>(
                initialValue: ['PASS','FAIL'].contains(values[field['id']]) ? values[field['id']].toString() : '',
                decoration: InputDecoration(labelText: field['label']?.toString() ?? 'Result'),
                items: const [DropdownMenuItem(value:'',child:Text('Not recorded')),DropdownMenuItem(value:'PASS',child:Text('Pass')),DropdownMenuItem(value:'FAIL',child:Text('Fail'))],
                onChanged: (value) => update(() => values[field['id'].toString()] = value ?? ''),
              )
            else if (field['type'] == 'LETTER_GRADE')
              DropdownButtonFormField<String>(
                initialValue: const ['A+','A','A-','B+','B','B-','C+','C','C-','D+','D','D-','F'].contains(values[field['id']]) ? values[field['id']].toString() : '',
                decoration: InputDecoration(labelText: field['label']?.toString() ?? 'Letter Grade'),
                items: [const DropdownMenuItem(value:'',child:Text('Not recorded')),...['A+','A','A-','B+','B','B-','C+','C','C-','D+','D','D-','F'].map((grade)=>DropdownMenuItem(value:grade,child:Text(grade)))],
                onChanged: (value) => update(() => values[field['id'].toString()] = value ?? ''),
              )
            else TextField(
              controller: controllers[field['id']?.toString() ?? ''],
              keyboardType: field['type'] == 'SCORE_1_10' ? TextInputType.number : field['type'] == 'PERCENT' || field['type'] == 'NUMBER' ? const TextInputType.numberWithOptions(decimal:true) : TextInputType.text,
              decoration: InputDecoration(labelText: '${field['label']}${field['required']==true?' *':''}', hintText: field['type'] == 'SCORE_1_10' ? '1–10' : null),
            ),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext,false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext,true), child: const Text('Save results')),
        ],
      )),
    );
    if (save == true) {
      for (final field in fields) {
        final id = field['id']?.toString() ?? '';
        if (field['type'] == 'CHECKBOX' || field['type'] == 'PASS_FAIL' || field['type'] == 'LETTER_GRADE') continue;
        final raw = controllers[id]?.text.trim() ?? '';
        values[id] = raw.isEmpty ? null : field['type'] == 'SCORE_1_10' ? (int.tryParse(raw) ?? raw) : (field['type'] == 'NUMBER' || field['type'] == 'PERCENT') ? (double.tryParse(raw) ?? raw) : raw;
      }
      setState(() => _busy = true);
      try {
        final updated = await _api.updateClassStudent(classId: detail.id, enrollmentId: student.id, attendance: student.attendance, customValues: fields.isEmpty ? null : values, writtenScore: showWritten ? double.tryParse(writtenController.text.trim()) : null, ccfScore: showCcf ? double.tryParse(ccfController.text.trim()) : null);
        _setDetail(updated);
      } catch (error) {
        if (mounted) setState(() => _error = error.toString());
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    for (final controller in controllers.values) { controller.dispose(); }
  }

  void _jumpToMember(DepartmentClassStudent member, {required bool grading}) {
    setState(() {
      _studentId = member.id;
      _showAdditionalDetails = true;
      _showGrading = grading;
      _missingOnly = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _memberEditorKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut, alignment: 0.08);
      }
    });
  }

  Future<bool> _hasUnfinishedCloseoutWork() async {
    if (_skillDrafts.isNotEmpty) {
      _showChecklistMessage('Submit or discard unfinished skill selections before reviewing the sheet.');
      return true;
    }
    try {
      final pending = await _api.pendingClassMutationCountForClass(widget.classId);
      if (!mounted) return true;
      if (pending > 0) {
        _showChecklistMessage('This sheet has saved changes waiting to sync or review. Resolve them before approval.');
        return true;
      }
    } catch (_) {
      if (mounted) _showChecklistMessage('Unable to verify pending sheet changes. Review sync and try again.');
      return true;
    }
    return false;
  }

  Future<void> _reviewAndFinish() async {
    if (_detail == null || _busy || !_canManage) return;
    if (await _hasUnfinishedCloseoutWork() || !mounted) return;
    late final DepartmentClassDetail detail;
    late final DepartmentCloseValidation validation;
    try {
      // The review must reflect the canonical saved record, including any
      // template values changed during documentation closeout.
      detail = await _api.getTrainingSheet(widget.classId);
      if (!mounted) return;
      _setDetail(detail);
      validation = await _api.validateClassClosure(detail.id);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Unable to refresh the Training Sheet for review: $error');
      }
      return;
    }
    if (!mounted) return;
    final memberIssues = detail.roster
        .where((member) => _missingFor(detail, member).isNotEmpty)
        .toList();
    final serverIssues = validation.missing;
    final hasMissingItems =
        memberIssues.isNotEmpty || serverIssues.isNotEmpty || !validation.canClose;
    final selection = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final errorColor = Theme.of(sheetContext).colorScheme.error;
        final ceSummary = detail.ceCredits
            .where((item) => (item['hours'] as num?)?.toDouble() != null && (item['hours'] as num).toDouble() > 0)
            .map((item) => '${item['category']} ${(item['hours'] as num).toDouble().toStringAsFixed(2)} hr')
            .join(' · ');
        Widget summaryRow(String label, String value, {bool required = false}) =>
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 112, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800))),
                Expanded(child: Text(value.isEmpty ? (required ? 'Required — not completed' : 'Not recorded') : value,
                    style: TextStyle(color: value.isEmpty && required ? errorColor : null,
                        fontWeight: value.isEmpty && required ? FontWeight.w800 : null))),
              ]),
            );
        final tiles = <Widget>[
          Card(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(detail.title, style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                summaryRow('Start', _recordDate(detail.startsAt), required: true),
                summaryRow('End', _recordDate(detail.endsAt), required: true),
                summaryRow('Total hours', detail.creditHours > 0 ? detail.creditHours.toStringAsFixed(2) : '', required: true),
                summaryRow('Category', detail.trainingCategory.replaceAll('_', ' '), required: true),
                if (ceSummary.isNotEmpty) summaryRow('CE category hours', ceSummary),
                summaryRow('Shift', detail.shift),
                summaryRow('Station / facility', detail.station.isNotEmpty ? detail.station : detail.location),
                summaryRow('Checklist', detail.checklistTitle),
                summaryRow('Roster', '${detail.roster.length} students · ${detail.roster.where((m) => m.attendance == 'PRESENT').length} present'),
                summaryRow(
                  'Description',
                  detail.notes,
                  required: detail.requiredFields.contains('DESCRIPTION'),
                ),
              ]),
            ),
          ),
          Card(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Class roster (${detail.roster.length})', style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                if (detail.roster.isEmpty)
                  const Text('No students are on the roster yet.')
                else
                  for (final member in detail.roster)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(member.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text([
                        member.attendance.replaceAll('_', ' '),
                        if (member.writtenScore != null) 'Test ${member.writtenScore!.toStringAsFixed(1)}%',
                        if (member.ccfScore != null) 'CCF ${member.ccfScore!.toStringAsFixed(1)}%',
                        '${member.results.length} skill result${member.results.length == 1 ? '' : 's'}',
                        'Result: ${_displayResult(detail, member).replaceAll('_', ' ')}',
                      ].join(' · ')),
                    ),
              ]),
            ),
          ),
          if (hasMissingItems)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: errorColor.withValues(alpha: .08),
                border: Border.all(color: errorColor),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(children: [
                Icon(Icons.error_outline_rounded, color: errorColor),
                const SizedBox(width: 10),
                Expanded(child: Text('Required information', style: TextStyle(color: errorColor, fontWeight: FontWeight.w900))),
              ]),
            ),
          for (final item in serverIssues)
            ListTile(
              leading: Icon(Icons.error_outline_rounded, color: errorColor),
              title: Text(
                item.message,
                style: TextStyle(color: errorColor, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(item.action, style: TextStyle(color: errorColor)),
            ),
          for (final member in memberIssues)
            ListTile(
              leading: Icon(Icons.error_outline_rounded, color: errorColor),
              title: Text(
                '${member.name} needs attention',
                style: TextStyle(color: errorColor, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                _missingFor(detail, member),
                style: TextStyle(color: errorColor),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pop(sheetContext, member),
            ),
          if (!validation.canClose && serverIssues.isEmpty && memberIssues.isEmpty)
            ListTile(
              leading: Icon(Icons.error_outline_rounded, color: errorColor),
              title: Text(
                'The server still requires more information.',
                style: TextStyle(color: errorColor, fontWeight: FontWeight.w700),
              ),
            ),
          if (!hasMissingItems)
            const ListTile(
              leading: Icon(Icons.check_circle_outline, color: Colors.green),
              title: Text('All required closeout items are ready.'),
              subtitle: Text('The final approval will close the sheet and send it to the department RMS queue.'),
            ),
        ];
        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Final review & approval',
                        style: Theme.of(sheetContext).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        hasMissingItems
                            ? 'Review the full record below. Required information that is incomplete is shown in red.'
                            : 'All required items are ready. Review the record, then finalize and approve it.',
                      ),
                    ],
                  ),
                ),
                Expanded(child: ListView(children: tiles)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.pop(sheetContext, 'print_preview'),
                          icon: const Icon(Icons.print_outlined, size: 18),
                          label: const Text('Print'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => Navigator.pop(sheetContext, 'edit_details'),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => Navigator.pop(
                            sheetContext,
                            hasMissingItems
                                ? (memberIssues.isNotEmpty ? memberIssues.first : 'edit')
                                : 'approve',
                          ),
                          icon: Icon(
                            hasMissingItems
                                ? Icons.edit_note_rounded
                                : Icons.verified_outlined,
                            size: 18,
                          ),
                          label: Text(hasMissingItems ? 'Complete' : 'Approve'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    if (selection is DepartmentClassStudent) {
      _jumpToMember(selection, grading: selection.attendance == 'PRESENT');
    } else if (selection == 'edit') {
      if (await _editTrainingDocumentation() && mounted) await _reviewAndFinish();
    } else if (selection == 'edit_details') {
      if (await _editTrainingDocumentation() && mounted) await _reviewAndFinish();
    } else if (selection == 'print_preview') {
      try {
        var departmentName = context.read<AppModeController>().departmentLink?.departmentName ?? '';
        try {
          final record = await _api.getClosedTrainingExportRecord(detail.id);
          final department = record['department'];
          if (department is Map && (department['name']?.toString().trim().isNotEmpty ?? false)) {
            departmentName = department['name'].toString().trim();
          }
        } catch (_) {
          // Drafts may not have a closed export record.
        }
        final bytes = await _buildTrainingRecordPdf(detail, departmentName);
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Training Sheet Preview');
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to print training sheet: $error')),
        );
      }
      if (mounted) await _reviewAndFinish();
    } else if (selection == 'approve' && validation.canClose) {
      await _closeAndApproveTraining();
    }
  }

  Future<void> _setRosterAttendance(DepartmentClassStudent member, String attendance) async {
    final detail = _detail;
    if (detail == null || _busy || detail.status == 'COMPLETE' ||
        member.attendance == attendance) return;
    setState(() { _busy = true; _error = null; });
    try {
      final saved = await _api.updateClassStudentDurable(
        classId: detail.id, enrollmentId: member.id, attendance: attendance,
      );
      if (saved.detail != null) {
        _setDetail(saved.detail!);
        _nextStudent();
      }
      if (saved.queued && mounted) {
        context.read<DepartmentInboxController>().submissionQueued();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Attendance saved on device; waiting to sync.')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Attendance was not confirmed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _nextStudent() {
    final roster = _detail?.roster ?? const <DepartmentClassStudent>[];
    if (roster.isEmpty) return;
    final index = roster.indexWhere((item) => item.id == _studentId);
    // Prefer the next member who still needs attendance or a required skill.
    for (var offset = 1; offset <= roster.length; offset++) {
      final candidate = roster[(index + offset) % roster.length];
      if (_missingFor(_detail!, candidate).isNotEmpty) {
        setState(() => _studentId = candidate.id);
        return;
      }
    }
    setState(() => _studentId = roster[(index + 1) % roster.length].id);
  }

  int _requiredSkillCount(DepartmentClassDetail detail) =>
      detail.sections.expand((section) => section.skills).where((skill) => skill.required).length;

  int _recordedRequiredCount(DepartmentClassDetail detail, DepartmentClassStudent student) {
    final requiredIds = detail.sections.expand((section) => section.skills).where((skill) => skill.required).map((skill) => skill.id).toSet();
    return student.results.where((result) => requiredIds.contains(result.requirementId) &&
        const {'PASS', 'FAIL', 'NEEDS_REMEDIATION', 'NOT_APPLICABLE'}.contains(result.result))
        .map((result) => result.requirementId).toSet().length;
  }
  String get _registrationUrl => _detail?.registrationToken.isNotEmpty == true ? 'https://responderroadmap.com/class-join/${_detail!.registrationToken}' : '';

  Future<void> _registration(String action) async {
    if (_detail == null || _busy) return; setState(()=>_busy=true);
    try { _setDetail(await _api.manageClassRegistration(classId: widget.classId, action: action)); }
    catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<bool> _editTrainingDocumentation() async {
    final d = _detail;
    if (d == null || _busy || d.status == 'COMPLETE') return false;
    DateTime start = d.startsAt?.toLocal() ?? DateTime.now();
    DateTime? end = d.endsAt?.toLocal();
    final narrative = TextEditingController(text:d.notes);
    final station = TextEditingController(
      text: d.station.trim().isNotEmpty ? d.station : d.location,
    );
    final hours = TextEditingController(text:d.creditHours > 0 ? d.creditHours.toString() : '');
    String trainingCategory = d.trainingCategory;
    String shift = d.shift;
    late final List<DepartmentTrainingSheetTemplate> templates;
    var ceComponents = <DepartmentTrainingSheetComponentTemplate>[];
    try {
      templates = await _api.listTrainingSheetTemplates();
      try {
        ceComponents = (await _api.listTrainingSheetComponents())
            .where((component) => component.kind == 'EMS_CE_LIST' && !component.archived)
            .toList(growable: false);
      } catch (_) {
        // Existing template CE categories remain available if component loading
        // is temporarily unavailable.
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Unable to load Training Sheet templates: $error');
      }
      narrative.dispose(); station.dispose(); hours.dispose();
      return false;
    }
    if (templates.isEmpty) {
      if (mounted) {
        setState(() => _error = 'Create a Training Sheet template on the dashboard before closing this class.');
      }
      narrative.dispose(); station.dispose(); hours.dispose();
      return false;
    }
    final initialTemplate = templates.where((template) =>
        template.id == d.trainingSheetTemplateId ||
        (d.templateName.isNotEmpty && template.name == d.templateName)).firstOrNull;
    String selectedTemplateId = initialTemplate?.id ?? '';
    var activeRequiredFields = <String>{...d.requiredFields};
    final existingCeCredits = <String, double>{
      for (final item in d.ceCredits)
        if (item['category']?.toString().trim().isNotEmpty == true)
          item['category'].toString(): (item['hours'] as num?)?.toDouble() ?? 0,
    };
    var ceCategories = existingCeCredits.keys.toList(growable: false);
    if (ceCategories.isEmpty && initialTemplate != null) {
      ceCategories = _ceCategoriesForTemplate(initialTemplate);
    }

    final ceOptions = <Map<String, dynamic>>[];
    for (final component in ceComponents) {
      final groups = component.data['ceGroups'];
      if (groups is List && groups.isNotEmpty) {
        for (final rawGroup in groups.whereType<Map>()) {
          final groupName = rawGroup['name']?.toString().trim() ?? '';
          final rawCategories = rawGroup['categories'];
          final categories = rawCategories is List
              ? rawCategories.map((value) => value.toString().trim())
                  .where((value) => value.isNotEmpty)
                  .map((value) => groupName.isEmpty ? value : '$groupName — $value')
                  .toList(growable: false)
              : const <String>[];
          if (categories.isNotEmpty) {
            ceOptions.add({
              'key': '${component.id}::${groupName.isEmpty ? 'Other' : groupName}',
              'label': groupName.isEmpty ? component.name : '${component.name} · $groupName',
              'categories': categories,
            });
          }
        }
      } else {
        final legacyCredits = component.data['ceCredits'];
        if (legacyCredits is List) {
          final categories = legacyCredits.whereType<Map>()
              .map((item) => item['category']?.toString().trim() ?? '')
              .where((category) => category.isNotEmpty)
              .toSet().toList(growable: false);
          if (categories.isNotEmpty) {
            ceOptions.add({
              'key': '${component.id}::EMS',
              'label': '${component.name} · EMS',
              'categories': categories,
            });
          }
        }
      }
    }

    final matchingCeOption = ceOptions.where((option) {
      final categories = (option['categories'] as List).cast<String>();
      return ceCategories.isNotEmpty &&
          ceCategories.every(categories.contains);
    }).firstOrNull;
    String selectedCeOptionKey = matchingCeOption?['key']?.toString() ?? '';
    final ceControllers = <String, TextEditingController>{
      for (final category in ceCategories)
        category: TextEditingController(
          text: existingCeCredits[category]?.toString() ??
              d.ceCredits.where((item) => item['category'] == category)
                  .map((item) => item['hours']).firstOrNull?.toString() ?? '',
        ),
    };

    int parseHoursToMinutes(String raw) {
      final value = double.tryParse(raw.trim()) ?? 0;
      if (value <= 0) return 0;
      return TrainingTimeCalculator.roundMinutesToQuarterHour(
        (value * 60).round(),
      );
    }

    String formatLocalDateTime(DateTime dateTime) {
      final local = dateTime.toLocal();
      final hour = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
      final period = local.hour >= 12 ? 'PM' : 'AM';
      String two(int v) => v.toString().padLeft(2, '0');
      return '${local.month}/${local.day}/${local.year} $hour:${two(local.minute)} $period';
    }
    Future<DateTime?> chooseTime(BuildContext dialogContext, DateTime initial) async {
      final day = await showDatePicker(
        context:dialogContext, initialDate:initial,
        firstDate:DateTime(2020), lastDate:DateTime.now().add(const Duration(days:730)),
      );
      if (day == null || !dialogContext.mounted) return null;
      final time = await showTimePicker(
        context: dialogContext,
        initialTime: TimeOfDay.fromDateTime(initial),
        initialEntryMode: TimePickerEntryMode.inputOnly,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(alwaysUse24HourFormat: media.alwaysUse24HourFormat),
            child: child ?? const SizedBox.shrink(),
          );
        },
      );
      if (time == null) return null;
      return DateTime(day.year,day.month,day.day,time.hour,time.minute);
    }
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, update) {
          final hasCeCategories = ceCategories.isNotEmpty;
          final elapsedMinutes = TrainingTimeCalculator.elapsedMinutes(start, end);
          final roundedElapsedMinutes = elapsedMinutes == null
              ? null
              : TrainingTimeCalculator.roundMinutesToQuarterHour(elapsedMinutes);
          final split = (elapsedMinutes == null)
              ? null
              : TrainingTimeCalculator.splitDayNight(
                  startLocal: start,
                  endLocal: end!,
                  definition: TrainingTimeCalculator.defaultDayNight,
                );
          final roundedSplit = split == null
              ? null
              : TrainingTimeCalculator.roundDayNightSplitToQuarterHour(split);
          final allocatedMinutes = hasCeCategories
              ? ceCategories.fold<int>(0, (sum, category) =>
                  sum + parseHoursToMinutes(ceControllers[category]?.text ?? ''))
              : 0;
          final overAllocated = roundedElapsedMinutes != null &&
              allocatedMinutes > roundedElapsedMinutes;
          final invalidCeIncrement = hasCeCategories && ceCategories.any((category) {
            final raw = ceControllers[category]?.text.trim() ?? '';
            if (raw.isEmpty) return false;
            final value = double.tryParse(raw);
            if (value == null || !value.isFinite || value < 0 || value > 24) return true;
            final minuteValue = value * 60;
            final roundedMinutes = minuteValue.round();
            return (minuteValue - roundedMinutes).abs() > 0.01 ||
                roundedMinutes % 15 != 0;
          });
          final remainingMinutes = roundedElapsedMinutes == null
              ? null
              : (roundedElapsedMinutes - allocatedMinutes);

          return AlertDialog(
            title: const Text('Finish Training Documentation'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      color: Theme.of(dialogContext).colorScheme.surfaceVariant,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(children: [
                          Icon(Icons.schedule_rounded, color: FireOpsFeatureColors.training),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('Time & hours', style: Theme.of(dialogContext).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900)),
                              const SizedBox(height: 4),
                              Text(
                                roundedElapsedMinutes == null
                                    ? 'Duration: Pending (set End Time)'
                                    : 'Training hours: ${formatQuarterHoursFromMinutes(roundedElapsedMinutes)}',
                                style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: roundedElapsedMinutes == null
                                      ? Theme.of(dialogContext).colorScheme.error
                                      : null,
                                ),
                              ),
                              if (roundedSplit != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    'Day ${formatQuarterHoursFromMinutes(roundedSplit.dayMinutes)} · Night ${formatQuarterHoursFromMinutes(roundedSplit.nightMinutes)}',
                                    style: Theme.of(dialogContext).textTheme.bodySmall,
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(TrainingTimeCalculator.defaultDayNight.label, style: Theme.of(dialogContext).textTheme.bodySmall),
                              ),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final chosen = await chooseTime(dialogContext, start);
                        if (chosen != null) update(() => start = chosen);
                      },
                      icon: const Icon(Icons.schedule),
                      label: Text('Start Time: ${formatLocalDateTime(start)}'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      style: end == null
                          ? OutlinedButton.styleFrom(
                              foregroundColor: Theme.of(dialogContext).colorScheme.error,
                              side: BorderSide(color: Theme.of(dialogContext).colorScheme.error, width: 1.5),
                            )
                          : null,
                      onPressed: () async {
                        final chosen = await chooseTime(dialogContext, end ?? start);
                        if (chosen != null) update(() => end = chosen);
                      },
                      icon: const Icon(Icons.schedule),
                      label: Text(end == null ? 'End Time: Required' : 'End Time: ${formatLocalDateTime(end!)}'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: selectedTemplateId.isEmpty ? null : selectedTemplateId,
                      decoration: InputDecoration(
                        labelText: 'Training category *',
                        errorText: selectedTemplateId.isEmpty ? 'Required' : null,
                      ),
                      hint: const Text('Select a Training Sheet template'),
                      items: templates.map((template) => DropdownMenuItem(
                        value: template.id,
                        child: Text(template.name),
                      )).toList(growable: false),
                      onChanged: (value) => update(() {
                        selectedTemplateId = value ?? '';
                        final selected = templates.where((template) =>
                            template.id == selectedTemplateId).firstOrNull;
                        if (selected == null) return;
                        trainingCategory = selected.trainingCategory;
                        activeRequiredFields = {
                          ...d.departmentRequiredFields,
                          ...selected.requiredFields.map((field) => field.toUpperCase()),
                        };
                        ceCategories = _ceCategoriesForTemplate(selected);
                        final matchingOption = ceOptions.where((option) {
                          final categories = (option['categories'] as List).cast<String>();
                          return ceCategories.isNotEmpty &&
                              ceCategories.every(categories.contains);
                        }).firstOrNull;
                        selectedCeOptionKey = matchingOption?['key']?.toString() ?? '';
                        for (final category in ceCategories) {
                          ceControllers.putIfAbsent(category, () => TextEditingController(
                            text: d.ceCredits.where((item) =>
                                item['category'] == category).map((item) =>
                                item['hours']).firstOrNull?.toString() ?? '',
                          ));
                        }
                      }),
                    ),
                    if (ceOptions.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: selectedCeOptionKey.isEmpty ? null : selectedCeOptionKey,
                        decoration: const InputDecoration(labelText: 'CE category set'),
                        hint: const Text('Choose CE categories for this class'),
                        items: ceOptions.map((option) => DropdownMenuItem(
                          value: option['key'] as String,
                          child: Text(option['label'] as String, maxLines: 3),
                        )).toList(growable: false),
                        onChanged: (value) => update(() {
                          selectedCeOptionKey = value ?? '';
                          final selected = ceOptions.where((option) =>
                              option['key'] == selectedCeOptionKey).firstOrNull;
                          if (selected == null) return;
                          ceCategories = (selected['categories'] as List).cast<String>();
                          for (final category in ceCategories) {
                            ceControllers.putIfAbsent(category, () => TextEditingController(
                              text: existingCeCredits[category]?.toString() ?? '',
                            ));
                          }
                        }),
                      ),
                      const SizedBox(height: 4),
                      const Text('Select a CE set, then enter the hours that apply. CE assignment is optional.'),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: station,
                      decoration: const InputDecoration(
                        labelText: 'Station / facility',
                        hintText: 'Station 181',
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: shift,
                      decoration: const InputDecoration(labelText: 'Shift / platoon'),
                      items: <String>{'', 'A', 'B', 'C', 'DAY', 'NIGHT', if (shift.isNotEmpty) shift}
                          .map((value) => DropdownMenuItem(
                                value: value,
                                child: Text(value.isEmpty ? 'Not selected' : value),
                              ))
                          .toList(growable: false),
                      onChanged: (value) => update(() => shift = value ?? ''),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: narrative,
                      maxLines: 4,
                      onChanged: (_) => update(() {}),
                      decoration: InputDecoration(
                        labelText: 'Short class description / objectives${activeRequiredFields.contains('DESCRIPTION') ? ' *' : ''}',
                        hintText: 'Briefly describe what was taught and practiced',
                        errorText: activeRequiredFields.contains('DESCRIPTION') && narrative.text.trim().isEmpty
                            ? 'Required by this Training Sheet setup'
                            : null,
                      ),
                    ),
                    if (hasCeCategories) ...[
                      const SizedBox(height: 14),
                      Text('Assign CE hours by category', style: Theme.of(dialogContext).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      const Text('Enter CE credit in 0.25-hour increments. Total credit cannot exceed rounded training hours.'),
                      if (invalidCeIncrement)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            'Use 0.25-hour increments for every CE category.',
                            style: TextStyle(
                              color: Theme.of(dialogContext).colorScheme.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ...ceCategories.map((category) => Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: TextField(
                          controller: ceControllers[category],
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => update(() {}),
                          decoration: InputDecoration(labelText: '$category hours', hintText: '0.25 increments'),
                        ),
                      )),
                      const SizedBox(height: 8),
                      if (roundedElapsedMinutes != null) ...[
                        Row(children: [
                          Expanded(child: Text('Assigned', style: Theme.of(dialogContext).textTheme.bodySmall)),
                          Text(
                            formatQuarterHoursFromMinutes(allocatedMinutes),
                            style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w900, color: LightModeColors.purple),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: roundedElapsedMinutes == 0
                              ? 0
                              : (allocatedMinutes / roundedElapsedMinutes).clamp(0, 1),
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(999),
                          backgroundColor: Theme.of(dialogContext).colorScheme.surfaceVariant,
                          color: overAllocated ? Theme.of(dialogContext).colorScheme.error : FireOpsSemanticColors.green,
                        ),
                        const SizedBox(height: 6),
                        Row(children: [
                          Expanded(child: Text('Remaining', style: Theme.of(dialogContext).textTheme.bodySmall)),
                          Text(
                            remainingMinutes == null
                                ? '—'
                                : (remainingMinutes < 0
                                    ? 'Over by ${formatQuarterHoursFromMinutes(-remainingMinutes)}'
                                    : formatQuarterHoursFromMinutes(remainingMinutes)),
                            style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: overAllocated ? Theme.of(dialogContext).colorScheme.error : FireOpsSemanticColors.green,
                            ),
                          ),
                        ]),
                        if (overAllocated)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'Total assigned credit cannot exceed class duration.',
                              style: TextStyle(color: Theme.of(dialogContext).colorScheme.error, fontWeight: FontWeight.w700),
                            ),
                          ),
                      ] else
                        const Text('Set End Time to validate credit allocations.'),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: end == null || overAllocated || invalidCeIncrement || (activeRequiredFields.contains('DESCRIPTION') && narrative.text.trim().isEmpty)
                    ? null
                    : () {
                        final ceCredits = <String, double>{
                          for (final entry in ceControllers.entries)
                            if (entry.key.trim().isNotEmpty)
                              entry.key: (double.tryParse(entry.value.text.trim()) ?? 0).clamp(0, 24),
                        };

                        final creditHours = roundedElapsedMinutes == null ? 0.0 : (roundedElapsedMinutes / 60.0);

                        Navigator.pop(dialogContext, <String, dynamic>{
                          'startsAt': start,
                          'endsAt': end,
                          'notes': narrative.text.trim(),
                          'location': station.text.trim(),
                          'station': station.text.trim(),
                          'shift': shift,
                          'trainingCategory': trainingCategory,
                          'trainingSheetTemplateId': selectedTemplateId,
                          'creditHours': creditHours,
                          'ceCredits': ceCredits,
                        });
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    try {
      if (result == null || !mounted) return false;
      setState(() { _busy = true; _error = null; });

      final saved = await _api.updateTrainingSheetDocumentation(
        d.id,
        startsAt: (result['startsAt'] as DateTime),
        endsAt: (result['endsAt'] as DateTime?),
        notes: (result['notes'] as String? ?? ''),
        location: (result['location'] as String? ?? ''),
        station: (result['station'] as String? ?? ''),
        shift: (result['shift'] as String? ?? ''),
        trainingCategory: (result['trainingCategory'] as String? ?? ''),
        trainingSheetTemplateId: (result['trainingSheetTemplateId'] as String? ?? ''),
        creditHours: (result['creditHours'] as num?)?.toDouble() ?? 0,
        ceCredits: ((result['ceCredits'] as Map?)?.map(
              (key, value) => MapEntry(key.toString(), (value as num).toDouble()),
            )) ??
            const <String, double>{},
      );

      if (!mounted) return false;
      _setDetail(saved);
      return true;
    } catch (error) {
      debugPrint('Failed to update training documentation: $error');
      if (mounted) setState(() => _error = 'Unable to save training documentation: $error');
      return false;
    } finally {
      for (final controller in ceControllers.values) { controller.dispose(); }
      narrative.dispose();
      station.dispose();
      hours.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _closeAndApproveTraining() async {
    final detail = _detail;
    if (detail == null || _busy || !_canManage || detail.instructorApprovedAt != null) return;
    if (await _hasUnfinishedCloseoutWork() || !mounted) return;
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      _setDetail(await _api.approveTrainingSheet(detail.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Training sheet approved and closed.')),
        );
      }
    } catch (error) {
      debugPrint('Failed to approve training sheet: $error');
      if (mounted) setState(() => _error = 'Unable to approve training sheet: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approveTrainingSheet() async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Approve training sheet?'),
            content: const Text('This will close the training sheet and queue it for RMS processing.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Approve')),
            ],
          ),
        ) ??
        false;
    if (!ok || !mounted) return;
    await _closeAndApproveTraining();
  }

  Future<void> _markRmsEntered() async {
    final detail = _detail;
    if (detail == null || _busy) return;

    final reference = TextEditingController();
    final note = TextEditingController();
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark as entered into RMS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: reference,
              decoration: const InputDecoration(
                labelText: 'Reference (optional)',
                hintText: 'RMS incident / record number',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: note,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, (reference.text.trim(), note.text.trim())),
            child: const Text('Mark Entered'),
          ),
        ],
      ),
    );
    reference.dispose();
    note.dispose();
    if (result == null || !mounted) return;

    setState(() { _busy = true; _error = null; });
    try {
      _setDetail(
        await _api.markTrainingSheetEnteredIntoRms(
          detail.id,
          reference: result.$1,
          note: result.$2,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('RMS entry recorded.')),
        );
      }
    } on ResponderRoadmapApiException catch (e) {
      debugPrint('Failed to mark RMS entered: ${e.message}');
      if (mounted) setState(() => _error = e.message);
    } catch (error) {
      debugPrint('Failed to mark RMS entered: $error');
      if (mounted) setState(() => _error = 'Unable to mark as entered: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewPendingSkillSync() async {
    final detail = _detail;
    if (detail == null || _busy) return;

    int pending = 0;
    int conflicts = 0;
    try {
      pending = await _api.pendingSkillMutationCountForClass(detail.id);
      conflicts = await _api.pendingSkillConflictCountForClass(detail.id);
    } catch (error) {
      debugPrint('Failed to load pending sync counts: $error');
    }

    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Pending skill sync'),
        content: Text(
          pending == 0
              ? 'No pending offline skill submissions were found for this training sheet.'
              : 'There are $pending pending skill submission batch(es) for this training sheet.'
                  '${conflicts > 0 ? "\n\n$conflicts batch(es) have conflicts and need review." : ""}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, 'close'), child: const Text('Close')),
          if (pending > 0)
            FilledButton.tonal(
              onPressed: () => Navigator.pop(dialogContext, 'retry'),
              child: const Text('Retry sync'),
            ),
        ],
      ),
    );

    if (action != 'retry' || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      await _api.retryPendingClassMutations();
      _setDetail(await _api.getClass(detail.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Retry started for pending submissions.')),
        );
      }
    } catch (error) {
      debugPrint('Failed to retry pending class mutations: $error');
      if (mounted) setState(() => _error = 'Unable to retry pending sync: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _repeatTraining() async {
    final d=_detail; if(d==null||_busy)return;
    final date=await showDatePicker(context:context,initialDate:DateTime.now().add(const Duration(days:7)),firstDate:DateTime.now(),lastDate:DateTime.now().add(const Duration(days:730)));
    if(date==null||!mounted)return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(d.startsAt?.toLocal() ?? DateTime.now()),
      initialEntryMode: TimePickerEntryMode.inputOnly,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(alwaysUse24HourFormat: media.alwaysUse24HourFormat),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if(time==null||!mounted)return;
    final when=DateTime(date.year,date.month,date.day,time.hour,time.minute);
    final ok=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(title:const Text('Repeat Training?'),content:Text('Create a new training sheet for ${d.title} on ${when.toLocal()}?\n\nThe new sheet starts as a draft with QR sign-in off. Roster, attendance, skill results, notes, signatures, completion status and old timestamps are not copied.'),actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Create Repeat'))]))??false;
    if (!ok || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await _api.repeatTrainingSheet(d, startsAt: when);
      if(!mounted)return;
      context.go('${AppRoutes.departmentTrainingSheets}/${created.id}');
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _exportCsv() async {
    final d=_detail; if(d==null||d.status!='COMPLETE'||_busy)return;
    setState(()=>_busy=true);
    try{
      final bytes=await _api.downloadClosedTrainingCsv(widget.classId);
      final dir=await getTemporaryDirectory();
      final safe=d.title.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'),'_');
      final file=File('${dir.path}/${safe.isEmpty?'training':safe}_${d.id}.csv');
      await file.writeAsBytes(bytes,flush:true);
      await Share.shareXFiles([XFile(file.path,mimeType:'text/csv')],subject:'${d.title} training record',text:'Closed Responder Roadmap training record for retention or manual RMS entry.');
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  String _recordDate(DateTime? value) {
    if (value == null) return 'Not recorded';
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    final hour = local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${local.month}/${local.day}/${local.year} $hour:${two(local.minute)} $period';
  }

  Future<Uint8List> _buildTrainingRecordPdf(
    DepartmentClassDetail detail,
    String departmentName,
  ) async {
    final document = pw.Document(
      title: '${detail.title} Training Record',
      author: departmentName.isEmpty ? 'Responder Roadmap' : departmentName,
      subject: detail.status == 'COMPLETE' ? 'Completed department training record' : 'Draft department training record',
    );
    final skillIds = <String>{
      for (final section in detail.sections)
        for (final skill in section.skills) skill.id,
    }.toList(growable: false);
    final skillNumbers = <String, int>{
      for (var index = 0; index < skillIds.length; index++)
        skillIds[index]: index + 1,
    };
    final skillById = {
      for (final section in detail.sections)
        for (final skill in section.skills) skill.id: skill,
    };
    String pdfText(String value) => pdfSafeText(value);
    String checklistResultLabel(String? result) {
      if (result == null || result == 'NOT_EVALUATED') return 'NE';
      if (result == 'PASS' || result == 'FAIL') return result;
      if (result == 'NOT_APPLICABLE') return 'N/A';
      if (result == 'NEEDS_REMEDIATION' || result == 'REMEDIATION') return 'R';
      return result.replaceAll('_', ' ');
    }

    final rosterRows = detail.roster.asMap().entries.map((entry) {
      final student = entry.value;
      final scores = trainingScoreParts(
        customFields: detail.customFields,
        customValues: student.customValues,
        gradingConfig: detail.gradingConfig,
        finalResult: student.finalResult,
        writtenScore: student.writtenScore,
        ccfScore: student.ccfScore,
      );
      final resultLabel = student.attendance == 'ABSENT'
          ? 'ABSENT'
          : student.attendance == 'EXCUSED'
              ? 'EXCUSED'
              : formatTrainingOverallResult(student.finalResult);
      final results = {for (final result in student.results) result.requirementId: result.result};
      return <String>[
        '${entry.key + 1}', student.name,
        student.attendance.replaceAll('_', ' '),
        [...scores, resultLabel].join(' / '),
        for (final id in skillIds)
          student.attendance == 'ABSENT'
              ? 'A'
              : student.attendance == 'EXCUSED'
                  ? 'E'
                  : checklistResultLabel(results[id]),
      ];
    }).toList(growable: false);
    final ceRows = detail.ceCredits
        .where((item) => (item['hours'] as num?)?.toDouble() != null && (item['hours'] as num).toDouble() > 0)
        .map((item) => <String>[
              item['category']?.toString() ?? 'Other',
              (item['hours'] as num).toDouble().toStringAsFixed(2),
            ])
        .toList(growable: false);
    final totalCeHours = detail.ceCredits.fold<double>(
      0,
      (sum, item) => sum + ((item['hours'] as num?)?.toDouble() ?? 0),
    );

    final longChecklist = skillIds.length > 6;
    final landscape = !longChecklist && skillIds.length > 3;
    final pageFormat = landscape ? PdfPageFormat.letter.landscape : PdfPageFormat.letter;
    final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.Widget heading(String label) => pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(5),
      decoration: pw.BoxDecoration(color: PdfColors.grey300, border: pw.Border.all(width: .5)),
      child: pw.Text(pdfText(label), style: bold),
    );
    pw.Widget table(List<String> headers, List<List<String>> rows, {Map<int, pw.TableColumnWidth>? widths}) =>
      pw.TableHelper.fromTextArray(
        headers: headers.map(pdfText).toList(growable: false),
        data: rows
            .map((row) => row.map(pdfText).toList(growable: false))
            .toList(growable: false),
        columnWidths: widths,
        headerStyle: bold,
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
        cellStyle: const pw.TextStyle(fontSize: 8),
        cellPadding: const pw.EdgeInsets.all(4),
        border: pw.TableBorder.all(color: PdfColors.grey800, width: .5),
      );
    String recorded(String value) => value.trim().isEmpty ? 'Not recorded' : value;
    pw.Widget signature(String label) => pw.Container(
      height: 38,
      padding: const pw.EdgeInsets.all(5),
      decoration: pw.BoxDecoration(border: pw.Border.all(width: .5)),
      child: pw.Text(pdfText(label), style: bold),
    );
    pw.Widget resultLegend() => pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(5),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        border: pw.Border.all(color: PdfColors.grey700, width: .5),
      ),
      child: pw.Text(
        'Result key: PASS = Pass | FAIL = Fail | R = Needs remediation | '
        'NE = Not evaluated | N/A = Not applicable | A = Absent | E = Excused',
        style: const pw.TextStyle(fontSize: 7.5),
      ),
    );
    // Limit checklist columns so names and results remain readable on paper.
    final batches = <List<String>>[
      if (skillIds.isEmpty) <String>[],
      for (var i = 0; i < skillIds.length; i += 8)
        skillIds.skip(i).take(8).toList(),
    ];
    final studentBatches = trainingRosterColumnBatches(detail.roster.length);
    document.addPage(pw.MultiPage(
      pageFormat: pageFormat,
      // Keep the form anchored near the printable top edge. A bounded header is
      // important here: a max-height Column can reserve excess vertical space
      // in native print previews and push the whole form down the page.
      margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 30),
      header: (context) => pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
        pw.Text(pdfText(departmentName.isEmpty ? 'Responder Roadmap' : departmentName.toUpperCase()),
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 19, fontWeight: pw.FontWeight.bold, color: PdfColors.blueGrey900)),
        pw.Text('TRAINING SHEET', textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Divider(color: PdfColors.blueGrey900, thickness: 1),
      ]),
      footer: (context) => pw.Text(pdfText('Training ID: ${detail.id} | Page ${context.pageNumber} of ${context.pagesCount}'),
        style: const pw.TextStyle(fontSize: 8)),
      build: (context) => [
        table(['Training information', 'Recorded value', 'Time / administration', 'Recorded value'], [
          ['Training title', detail.title, 'Start', _recordDate(detail.startsAt)],
          ['Station / facility', recorded(detail.station.isNotEmpty ? detail.station : detail.location), 'End', _recordDate(detail.endsAt)],
          ['Training category', recorded(detail.trainingCategory.replaceAll('_', ' ')), 'Total hours', detail.creditHours.toStringAsFixed(2)],
          ['Checklist', recorded(detail.checklistTitle), 'CE hours', totalCeHours.toStringAsFixed(2)],
          ['Shift', recorded(detail.shift), 'Status', detail.status],
        ], widths: const {0: pw.FlexColumnWidth(1.1), 1: pw.FlexColumnWidth(2), 2: pw.FlexColumnWidth(1.1), 3: pw.FlexColumnWidth(1.7)}),
        pw.SizedBox(height: 8),
        heading('Training description / objectives / notes'),
        pw.Container(width: double.infinity, padding: const pw.EdgeInsets.all(6),
          decoration: pw.BoxDecoration(border: pw.Border.all(width: .5)),
          child: pw.Text(pdfText(recorded(detail.notes)), style: const pw.TextStyle(fontSize: 9))),
        pw.SizedBox(height: 8),
        if (ceRows.isNotEmpty) ...[
          table(['CE category', 'Awarded hours'], [...ceRows, ['Total CE hours', totalCeHours.toStringAsFixed(2)]]),
          pw.SizedBox(height: 8),
        ],
        if (longChecklist) ...[
          heading('Student roster and overall results'),
          table(
            ['#', 'Student name', 'Attendance', 'Overall result'],
            rosterRows.map((row) => row.take(4).toList()).toList(),
            widths: const {
              0: pw.FixedColumnWidth(20),
              1: pw.FlexColumnWidth(2.4),
              2: pw.FlexColumnWidth(1.2),
              3: pw.FlexColumnWidth(2),
            },
          ),
          pw.SizedBox(height: 8),
        ],
        if (!longChecklist)
          for (var batchIndex = 0; batchIndex < batches.length; batchIndex++) ...[
          heading(batchIndex == 0 ? 'Student roster and evaluation results' : 'Evaluation results - continued'),
          table(['#', 'Student name', 'Attendance', 'Scoring result', ...batches[batchIndex].map((id) => '${skillNumbers[id] ?? ''}')],
            rosterRows.map((row) => <String>[
              ...row.take(4),
              for (final id in batches[batchIndex]) row[4 + skillIds.indexOf(id)],
            ]).toList(),
            widths: <int, pw.TableColumnWidth>{
              0: const pw.FixedColumnWidth(20),
              1: const pw.FlexColumnWidth(2),
              2: const pw.FlexColumnWidth(1.1),
              3: const pw.FlexColumnWidth(1.6),
              for (var i = 0; i < batches[batchIndex].length; i++) i + 4: const pw.FlexColumnWidth(1),
            }),
          if (skillIds.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            resultLegend(),
          ],
          pw.SizedBox(height: 8),
        ],
        if (skillIds.isNotEmpty && !longChecklist) ...[
          heading('Station / skill reference'),
          for (final section in detail.sections) ...[
            pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: pw.Text(pdfText(section.title), style: bold)),
            for (final skill in section.skills)
              pw.Padding(padding: const pw.EdgeInsets.only(left: 8, bottom: 2),
                child: pw.Text(
                  pdfText(skill.description.isEmpty
                      ? '${skillNumbers[skill.id]}. ${skill.title}'
                      : '${skillNumbers[skill.id]}. ${skill.title}: ${skill.description}'),
                  style: const pw.TextStyle(fontSize: 8),
                )),
          ],
          pw.SizedBox(height: 8),
        ],
        if (!longChecklist) ...[
          pw.Row(children: [
            pw.Expanded(child: signature('Instructor name (print)')),
            pw.Expanded(child: signature('Instructor signature')),
            pw.SizedBox(width: 85, child: signature('Date')),
          ]),
          pw.SizedBox(height: 4),
          pw.Row(children: [
            pw.Expanded(child: signature('Training officer (if required)')),
            pw.Expanded(child: signature('Signature')),
            pw.SizedBox(width: 85, child: signature('Date')),
          ]),
        ],
      ],
    ));
    if (longChecklist) {
      for (var batchIndex = 0;
          batchIndex < studentBatches.length;
          batchIndex++) {
        final studentBatch = studentBatches[batchIndex];
        final isLastBatch = batchIndex == studentBatches.length - 1;
        document.addPage(pw.MultiPage(
          // Portrait output prevents AirPrint from cropping result columns.
          pageFormat: PdfPageFormat.letter,
          margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 30),
          header: (context) => pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text(
                pdfText(departmentName.isEmpty
                    ? 'Responder Roadmap'
                    : departmentName.toUpperCase()),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 15,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blueGrey900,
                ),
              ),
              pw.Text(
                studentBatch.isEmpty
                    ? 'TRAINING SHEET - CHECKLIST RESULTS'
                    : studentBatch.length == 1
                        ? 'TRAINING SHEET - CHECKLIST RESULTS: '
                            'STUDENT ${studentBatch.first + 1}'
                        : 'TRAINING SHEET - CHECKLIST RESULTS: '
                            'STUDENTS ${studentBatch.first + 1}-${studentBatch.last + 1}',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 3),
              pw.Divider(color: PdfColors.blueGrey900, thickness: 1),
            ],
          ),
          footer: (context) => pw.Text(
            pdfText('Training ID: ${detail.id} | Page ${context.pageNumber} of ${context.pagesCount}'),
            style: const pw.TextStyle(fontSize: 8),
          ),
          build: (context) => [
            table(
              [
                '#',
                'Checklist item',
                for (final studentIndex in studentBatch)
                  (studentIndex + 1).toString(),
              ],
              skillIds.map((id) {
                final skill = skillById[id];
                final checklistText = skill == null
                    ? 'Skill'
                    : skill.description.isEmpty
                        ? skill.title
                        : '${skill.title}: ${skill.description}';
                final skillIndex = skillIds.indexOf(id);
                return <String>[
                  '${skillNumbers[id] ?? ''}',
                  checklistText,
                  for (final studentIndex in studentBatch)
                    rosterRows[studentIndex][4 + skillIndex],
                ];
              }).toList(),
              widths: <int, pw.TableColumnWidth>{
                0: const pw.FixedColumnWidth(24),
                1: const pw.FlexColumnWidth(4),
                for (var i = 0; i < studentBatch.length; i++)
                  i + 2: const pw.FlexColumnWidth(1),
              },
            ),
            pw.SizedBox(height: 5),
            resultLegend(),
            if (isLastBatch) ...[
              pw.SizedBox(height: 10),
              pw.Row(children: [
                pw.Expanded(child: signature('Instructor name (print)')),
                pw.Expanded(child: signature('Instructor signature')),
                pw.SizedBox(width: 85, child: signature('Date')),
              ]),
              pw.SizedBox(height: 4),
              pw.Row(children: [
                pw.Expanded(child: signature('Training officer (if required)')),
                pw.Expanded(child: signature('Signature')),
                pw.SizedBox(width: 85, child: signature('Date')),
              ]),
            ],
          ],
        ));
      }
    }
    return document.save();
  }

  Future<void> _printTrainingRecord() async {
    final detail = _detail;
    if (detail == null || detail.status != 'COMPLETE' || _busy) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Training record PDF', style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Print with AirPrint or share the PDF to Files, email, or another app.'),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: () => Navigator.pop(sheetContext, 'print'), icon: const Icon(Icons.print_outlined), label: const Text('Print Record')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => Navigator.pop(sheetContext, 'share'), icon: const Icon(Icons.ios_share_outlined), label: const Text('Share / Save PDF')),
        ]),
      )),
    );
    if (action == null || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      var departmentName = context.read<AppModeController>().departmentLink?.departmentName ?? '';
      try {
        final record = await _api.getClosedTrainingExportRecord(detail.id);
        final department = record['department'];
        if (department is Map && (department['name']?.toString().trim().isNotEmpty ?? false)) {
          departmentName = department['name'].toString().trim();
        }
      } catch (_) {
        // The loaded canonical class still contains everything required to print.
      }
      final bytes = await _buildTrainingRecordPdf(detail, departmentName);
      final safe = detail.title.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      final name = '${safe.isEmpty ? 'training' : safe}_${detail.id}.pdf';
      if (action == 'print') {
        await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: name);
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Unable to create the training record PDF: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _printQr(String url, String title) async {
    final document = pw.Document();
    document.addPage(pw.Page(
      pageFormat: PdfPageFormat.letter,
      build: (context) => pw.Center(child: pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Text(pdfSafeText(title), style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 20),
          pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: url, width: 250, height: 250),
          pw.SizedBox(height: 16),
          pw.Text('Scan to sign in to this training class'),
          pw.SizedBox(height: 8),
          pw.Text(pdfSafeText(url), style: const pw.TextStyle(fontSize: 9)),
        ],
      )),
    ));
    await Printing.layoutPdf(
      onLayout: (format) async => document.save(),
      name: '${title.replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '')} QR Sign-in',
    );
  }

  Future<void> _showQr() async {
    final d=_detail; if(d==null)return;
    if(!d.registrationEnabled || d.registrationToken.isEmpty) await _registration('OPEN');
    if(!mounted||_registrationUrl.isEmpty)return;
    await showDialog<void>(context:context,builder:(context)=>AlertDialog(title:const Text('Crew QR Sign-in'),content:Column(mainAxisSize:MainAxisSize.min,children:[QrImageView(data:_registrationUrl,size:240),const SizedBox(height:12),const Text('Have attendees scan this code to join the live roster.',textAlign:TextAlign.center)]),actions:[TextButton.icon(onPressed:()=>_printQr(_registrationUrl,d.title),icon:const Icon(Icons.print_outlined),label:const Text('Print QR Code')),TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Done'))]));
    await _load();
  }

  Future<void> _addStudents() async {
    final detail=_detail;if(detail==null||_busy||detail.status=='COMPLETE')return;
    final setup=await _api.getClassSetup();
    if(!mounted)return;
    final selected=<String>{};
    var manualAttendance = 'PRESENT';
    final name=TextEditingController(),email=TextEditingController(),organization=TextEditingController();
    final action=await showDialog<String>(context:context,builder:(dialogContext)=>StatefulBuilder(
      builder:(dialogContext,update)=>AlertDialog(
        title:const Text('Add students'),
        content:SizedBox(width:460,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Department roster',style:Theme.of(dialogContext).textTheme.titleMedium),
          ...setup.members.map((member){final id=member['id']?.toString()??'';return CheckboxListTile(
            contentPadding:EdgeInsets.zero,dense:true,title:Text(member['name']?.toString()??'Member'),value:selected.contains(id),
            onChanged:id.isEmpty?null:(value)=>update((){if(value==true){selected.add(id);}else{selected.remove(id);}}));}),
          const Divider(height:28),Text('Guest / non-department student',style:Theme.of(dialogContext).textTheme.titleMedium),
          const SizedBox(height:4),const Text('Guests can be added, marked present, scored, evaluated, and included when you close the Training Sheet. They do not need a department account.'),
          const SizedBox(height:8),TextField(controller:name,onChanged:(_)=>update((){}),decoration:const InputDecoration(labelText:'Student name *')),
          const SizedBox(height:8),TextField(controller:email,onChanged:(_)=>update((){}),keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email (optional)')),
          const SizedBox(height:8),TextField(controller:organization,decoration:const InputDecoration(labelText:'Agency / organization (optional)')),
          const SizedBox(height:8),DropdownButtonFormField<String>(initialValue:manualAttendance,decoration:const InputDecoration(labelText:'Attendance'),items:const ['PRESENT','ABSENT','EXCUSED'].map((value)=>DropdownMenuItem(value:value,child:Text(value.replaceAll('_',' ')))).toList(),onChanged:(value)=>update(()=>manualAttendance=value??'PRESENT')),
          const SizedBox(height:4),const Text('Present guests must complete the same required scores and skill evaluations as department members.')
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('Cancel')),
          if(selected.isNotEmpty) FilledButton(onPressed:()=>Navigator.pop(dialogContext,'roster'),child:Text('Add ${selected.length} selected')),
          if(name.text.trim().isNotEmpty) FilledButton(onPressed:()=>Navigator.pop(dialogContext,'manual'),child:const Text('Add manual student'))],
      ),
    ));
    final manualName=name.text.trim(),manualEmail=email.text.trim(),manualOrganization=organization.text.trim(),attendance=manualAttendance;
    name.dispose();email.dispose();organization.dispose();
    if(action==null||!mounted)return;
    setState((){_busy=true;_error=null;});
    try{
      _setDetail(action=='roster'
        ? await _api.addTrainingSheetRosterMembers(detail.id,selected.toList())
        : await _api.addManualTrainingSheetStudent(detail.id,name:manualName,email:manualEmail,organization:manualOrganization,attendance:attendance));
    }catch(error){if(mounted)setState(()=>_error='Unable to add students: $error');}
    finally{if(mounted)setState(()=>_busy=false);}
  }


  Future<String?> _correctionNotes(String title) async {
    final controller = TextEditingController();
    return showDialog<String>(context: context, builder: (context) => AlertDialog(title: Text(title), content: TextField(controller: controller, maxLines: 4, autofocus: true, decoration: const InputDecoration(labelText: 'What must the student correct?')), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: () { if (controller.text.trim().isNotEmpty) Navigator.pop(context, controller.text.trim()); }, child: const Text('Save result'))]));
  }

  Future<void> _stageSkill(DepartmentClassStudent member, DepartmentClassSkill skill, String result) async {
    if (_busy || !_canProctor || _detail?.status == 'COMPLETE' || member.attendance != 'PRESENT') return;
    var notes = '';
    if (result == 'FAIL' || result == 'NEEDS_REMEDIATION') {
      final entered = await _correctionNotes(result == 'FAIL' ? 'Record failed skill' : 'Remediation required');
      if (entered == null || entered.trim().isEmpty || !mounted) return;
      notes = entered.trim();
    }
    setState(() {
      _draftSkillResults.putIfAbsent(member.id, () => {})[skill.id] = result;
      _draftSkillNotes.putIfAbsent(member.id, () => {})[skill.id] = notes;
      _draftSkillRevisions.putIfAbsent(member.id, () => {})[skill.id] = member.results
          .where((row) => row.requirementId == skill.id).firstOrNull?.updatedAt;
      _busy = true;
    });
    await _saveSkillDrafts();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _submitSkillDrafts(DepartmentClassStudent member) async {
    final detail = _detail;
    final pending = Map<String, String>.from(_draftSkillResults[member.id] ?? {});
    if (detail == null || _busy || !_canProctor || pending.isEmpty || detail.status == 'COMPLETE') return;
    final link = context.read<AppModeController>().departmentLink;
    if (_draftKey != null && (link == null || _draftKey != TrainingSheetSkillDraftStore.key(link.departmentId, link.userId, detail.id))) {
      _showChecklistMessage('Your department session changed. Reopen the Training Sheet before submitting.');
      return;
    }
    if (member.attendance != 'PRESENT') {
      setState(() => _error = 'Confirm this member as present before submitting skill results.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      final drafts = _skillDrafts.where((draft) => draft.enrollmentId == member.id);
      if (drafts.any((draft) => !draft.appliesTo(detail) || !draft.matchesRevision(detail))) {
        setState(() => _error = 'An official result or roster changed. Review the current record, then select the results again or discard unfinished selections. Nothing was submitted.');
        return;
      }
      final batch = drafts.map((draft) => draft.toJson()).toList(growable: false);
      final saved = await _api.recordClassSkillBatchDurable(
        classId: detail.id,
        results: batch,
      );
      if (saved.detail != null) _setDetail(saved.detail!);
      if (saved.queued && mounted) {
        context.read<DepartmentInboxController>().submissionQueued();
      }
      if (mounted) {
        setState(() {
          for (final key in pending.keys) {
            _draftSkillResults[member.id]?.remove(key);
            _draftSkillNotes[member.id]?.remove(key);
            _draftSkillRevisions[member.id]?.remove(key);
          }
          if (saved.queued) _error = 'Skill results are saved on this device and waiting to sync. Review sync before closing.';
        });
      }
      await _saveSkillDrafts();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saved.queued ? '${pending.length} skill result(s) saved and waiting to sync.' : '${pending.length} individual skill result(s) submitted together.'),
        ));
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'No staged results were cleared. Review the connection and submit again: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showChecklistMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _focusRoster() async {
    await Future<void>.delayed(Duration.zero);
    if (!_detailScrollController.hasClients) return;

    void revealRoster() {
      final target = _rosterSectionKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          alignment: 0.08,
        );
      }
    }

    if (_rosterSectionKey.currentContext == null) {
      await _detailScrollController.animateTo(
        _detailScrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => revealRoster());
  }

  Future<void> _openAttendanceStep() async {
    final detail = _detail;
    if (detail == null || !_canManageRoster) return;

    final selectedIds = <String>{};
    var saving = false;

    final finished = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, updateSheet) {
          final current = _detail;
          if (current == null) return const SizedBox.shrink();
          final roster = current.roster;
          final attendanceComplete = roster.isNotEmpty &&
              roster.every((member) => member.attendance != 'REGISTERED');
          final presentCount =
              roster.where((member) => member.attendance == 'PRESENT').length;
          final absentCount =
              roster.where((member) => member.attendance == 'ABSENT').length;
          final selectedCount =
              roster.where((member) => selectedIds.contains(member.id)).length;
          final allSelected =
              roster.isNotEmpty && selectedCount == roster.length;

          Future<void> saveSelected(String attendance) async {
            final ids = roster
                .where((member) => selectedIds.contains(member.id))
                .map((member) => member.id)
                .toList();
            if (ids.isEmpty || saving) return;
            updateSheet(() => saving = true);
            for (final id in ids) {
              final latest = _detail?.roster
                  .where((member) => member.id == id)
                  .firstOrNull;
              if (latest != null && latest.attendance != attendance) {
                await _setRosterAttendance(latest, attendance);
              }
              if (!mounted) return;
            }
            selectedIds.clear();
            if (sheetContext.mounted) {
              updateSheet(() => saving = false);
            }
          }

          Future<void> saveOne(
            DepartmentClassStudent member,
            String attendance,
          ) async {
            if (saving || member.attendance == attendance) return;
            updateSheet(() => saving = true);
            await _setRosterAttendance(member, attendance);
            if (sheetContext.mounted) {
              updateSheet(() => saving = false);
            }
          }

          return FractionallySizedBox(
            heightFactor: 0.94,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Roster & attendance',
                              style: Theme.of(sheetContext)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w900),
                            ),
                            Text(
                              roster.isEmpty
                                  ? 'Build the roster, then record attendance.'
                                  : '${roster.length} students · $presentCount present · $absentCount absent',
                              style: Theme.of(sheetContext).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed:
                            saving ? null : () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (_canManage) FilledButton.tonalIcon(
                        onPressed: saving || current.status == 'COMPLETE'
                            ? null
                            : () async {
                                await _addStudents();
                                if (sheetContext.mounted) {
                                  updateSheet(() {});
                                }
                              },
                        icon: const Icon(Icons.person_add_alt_1_rounded),
                        label: const Text('Add students'),
                      ),
                      if (_canManage) OutlinedButton.icon(
                        onPressed: saving ? null : () async {
                          await _showQr();
                          if (sheetContext.mounted) {
                            updateSheet(() {});
                          }
                        },
                        icon: const Icon(Icons.qr_code_2_rounded),
                        label: const Text('Roster QR'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (roster.isNotEmpty) ...[
                    Row(
                      children: [
                        Checkbox(
                          value: allSelected,
                          tristate: selectedCount > 0 && !allSelected,
                          onChanged: saving
                              ? null
                              : (value) => updateSheet(() {
                                    if (value == true) {
                                      selectedIds.addAll(
                                        roster.map((member) => member.id),
                                      );
                                    } else {
                                      selectedIds.clear();
                                    }
                                  }),
                        ),
                        Expanded(
                          child: Text(
                            allSelected
                                ? 'All students selected'
                                : selectedCount == 0
                                    ? 'Select all'
                                    : '$selectedCount selected',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: saving
                              ? null
                              : () => updateSheet(() {
                                    if (allSelected) {
                                      selectedIds.clear();
                                    } else {
                                      selectedIds.addAll(
                                        roster.map((member) => member.id),
                                      );
                                    }
                                  }),
                          child: Text(allSelected ? 'Clear' : 'Select all'),
                        ),
                      ],
                    ),
                    if (selectedCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: saving
                                    ? null
                                    : () => saveSelected('PRESENT'),
                                icon: const Icon(Icons.check_rounded),
                                label: const Text('Mark present'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: saving
                                    ? null
                                    : () => saveSelected('ABSENT'),
                                icon: const Icon(Icons.person_off_outlined),
                                label: const Text('Mark absent'),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  Expanded(
                    child: roster.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.groups_2_outlined,
                                    size: 52,
                                    color: Theme.of(sheetContext)
                                        .colorScheme
                                        .primary,
                                  ),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'No students on the roster yet.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 18,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Use the QR code, choose members from the department list, or add a student manually.',
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: roster.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final member = roster[index];
                              final selected =
                                  selectedIds.contains(member.id);
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Checkbox(
                                      value: selected,
                                      onChanged: saving
                                          ? null
                                          : (value) => updateSheet(() {
                                                if (value == true) {
                                                  selectedIds.add(member.id);
                                                } else {
                                                  selectedIds.remove(member.id);
                                                }
                                              }),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            member.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              ChoiceChip(
                                                label: const Text('Present'),
                                                selected:
                                                    member.attendance ==
                                                        'PRESENT',
                                                onSelected: saving ||
                                                        current.status ==
                                                            'COMPLETE'
                                                    ? null
                                                    : (_) => saveOne(
                                                          member,
                                                          'PRESENT',
                                                        ),
                                              ),
                                              ChoiceChip(
                                                label: const Text('Absent'),
                                                selected:
                                                    member.attendance ==
                                                        'ABSENT',
                                                onSelected: saving ||
                                                        current.status ==
                                                            'COMPLETE'
                                                    ? null
                                                    : (_) => saveOne(
                                                          member,
                                                          'ABSENT',
                                                        ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (member.attendance == 'REGISTERED')
                                      Icon(
                                        Icons.error_outline_rounded,
                                        color: Theme.of(sheetContext)
                                            .colorScheme
                                            .error,
                                      )
                                    else
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        color: Colors.green,
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 10),
                  if (!attendanceComplete && roster.isNotEmpty)
                    Text(
                      'Mark every student present or absent to finish this step.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(sheetContext).colorScheme.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: saving || !attendanceComplete
                        ? null
                        : () => Navigator.pop(sheetContext, true),
                    icon: saving
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.done_rounded),
                    label: const Text('Continue to skills & evaluations'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (finished == true && mounted && _detail?.status != 'COMPLETE') {
      if (_detail!.roster.any((member) => member.attendance == 'PRESENT')) {
        await _openSkillsStep();
      } else if (_canManage) {
        await _openReviewApprovalStep();
      }
    }
  }

  Future<void> _openSkillsStep() async {
    final detail = _detail;
    if (detail == null || !_canProctor) return;
    if (detail.status == 'COMPLETE') {
      if (mounted) setState(() => _showAdditionalDetails = true);
      await _focusRoster();
      return;
    }
    if (!detail.roster.any((member) => member.attendance == 'PRESENT')) {
      _showChecklistMessage('Confirm at least one student as present before grading skills.');
      if (_canManageRoster) await _openAttendanceStep();
      return;
    }
    await _showSkillsEvaluationWorkspace();
  }

  Future<void> _chooseEvaluationSetup() async {
    final detail = _detail;
    if (detail == null || _busy || !_canManage) return;
    setState(() { _busy = true; _error = null; });
    try {
      final results = await Future.wait<dynamic>([
        _api.listTrainingSheetTemplates(),
        _api.listTrainingSheetComponents(),
        _api.getClassSetup(),
      ]);
      if (!mounted) return;
      final templates = results[0] as List<DepartmentTrainingSheetTemplate>;
      final components = results[1] as List<DepartmentTrainingSheetComponentTemplate>;
      final gradingSystems = components.where((item) => item.kind == 'GRADING').toList(growable: false);
      const prebuiltTrainingSystems = <Map<String, String>>[
        {'id': 'PASS_FAIL', 'name': 'Pass / Fail', 'description': 'Record a clear pass or fail for each student.'},
        {'id': 'PERCENT', 'name': 'Percentage', 'description': 'Record a score from 0 to 100%.'},
        {'id': 'LETTER_GRADE', 'name': 'Letter Grade', 'description': 'Record A+ through F for each student.'},
        {'id': 'SCORE_1_10', 'name': '1–10 Score', 'description': 'Record a whole-number score from 1 to 10.'},
        {'id': 'CCF', 'name': 'CCF Score', 'description': 'Record the CCF score with an 80% pass mark.'},
      ];
      final setup = results[2] as DepartmentClassSetup;
      final choice = await showModalBottomSheet<Map<String, String>>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (sheetContext) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: .75,
          maxChildSize: .94,
          builder: (_, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.all(20),
            children: [
              Text('Add skills & evaluation setup', style: Theme.of(sheetContext).textTheme.headlineSmall),
              const SizedBox(height: 6),
              const Text('Choose a complete Training Sheet template, a department checklist, or a grading system. Your selection is copied to this class.'),
              const SizedBox(height: 18),
              if (templates.isNotEmpty) ...[
                Text('Saved class packages', style: Theme.of(sheetContext).textTheme.titleMedium),
                const Text('Selecting a package copies its checklist, grading rules, custom result fields, and CE allocation onto this sheet.'),
                for (final template in templates.where((item) =>
                    item.checklistVersionId.isNotEmpty || item.gradingConfig.isNotEmpty || item.customFields.isNotEmpty || item.ceCredits.isNotEmpty))
                  ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: Text(template.name),
                    subtitle: Text(
                      _trainingTemplateSummary(template),
                      maxLines: 8,
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                    ),
                    onTap: () => Navigator.pop(sheetContext, {
                      'trainingSheetTemplateId': template.id,
                    }),
                  ),
                const Divider(),
              ],
              Text('Department checklists', style: Theme.of(sheetContext).textTheme.titleMedium),
              for (final checklist in setup.checklists)
                ListTile(
                  leading: const Icon(Icons.checklist_rounded),
                  title: Text(checklist['title']?.toString() ?? 'Checklist'),
                  subtitle: Text('${checklist['skillCount'] ?? 0} skills · version ${checklist['version'] ?? ''}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(sheetContext, {
                    'checklistVersionId': checklist['id']?.toString() ?? '',
                  }),
                ),
              const Divider(),
              Text('Grading systems', style: Theme.of(sheetContext).textTheme.titleMedium),
              const Text('Use a prebuilt training system or one your department customized on the dashboard.'),
              for (final grading in prebuiltTrainingSystems)
                ListTile(
                  leading: const Icon(Icons.rule_rounded),
                  title: Text(grading['name']!),
                  subtitle: Text(grading['description']!),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(sheetContext, {
                    'prebuiltTrainingSystemId': grading['id']!,
                  }),
                ),
              if (gradingSystems.isNotEmpty) ...[
                Text('Department custom systems', style: Theme.of(sheetContext).textTheme.titleSmall),
                for (final grading in gradingSystems)
                  ListTile(
                    leading: const Icon(Icons.rule_rounded),
                    title: Text(grading.name),
                    subtitle: const Text('Applies grading rules and student result fields'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(sheetContext, {
                      'gradingComponentId': grading.id,
                    }),
                  ),
              ],
            ],
          ),
        ),
      );
      if (choice == null || !mounted) return;
      final selectedTemplate = templates.where((item) => item.id == choice['trainingSheetTemplateId']).firstOrNull;
      final selectedGrading = gradingSystems.where((item) => item.id == choice['gradingComponentId']).firstOrNull;
      final selectedPrebuilt = prebuiltTrainingSystems.where((item) => item['id'] == choice['prebuiltTrainingSystemId']).firstOrNull;
      final hasExistingSetup = detail.checklistVersionId.isNotEmpty ||
          detail.gradingConfig.isNotEmpty ||
          detail.customFields.isNotEmpty ||
          detail.ceCredits.isNotEmpty;
      if ((selectedTemplate != null || selectedGrading != null || selectedPrebuilt != null) && hasExistingSetup) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(selectedTemplate != null ? 'Apply this class package?' : 'Apply this grading system?'),
            content: Text(selectedTemplate != null
                ? 'This replaces the current grading rules and custom result fields. If the package has a CE allocation, it replaces the current CE breakdown too. Existing student records remain attached to the class.'
                : 'This replaces the current grading rules and student result fields. Existing students and recorded checklist results remain attached to the class.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep current setup')),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(selectedTemplate != null ? 'Apply package' : 'Apply grading system'),
              ),
            ],
          ),
        );
        if (replace != true || !mounted) return;
      }
      setState(() => _busy = true);
      final updated = await _api.updateClassEvaluationSetup(
        classId: detail.id,
        trainingSheetTemplateId: choice['trainingSheetTemplateId'] ?? '',
        checklistVersionId: choice['checklistVersionId'] ?? '',
        gradingComponentId: choice['gradingComponentId'] ?? '',
        prebuiltTrainingSystemId: choice['prebuiltTrainingSystemId'] ?? '',
      );
      _setDetail(updated);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Instructor setup copied to this Training Sheet')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'Unable to add evaluation setup: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showSkillsEvaluationWorkspace() async {
    if (!mounted) return;
    final finished = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, updateSheet) {
          final detail = _detail!;
          final skills = detail.sections.expand((section) => section.skills).toList();
          final present = detail.roster.where((member) => member.attendance == 'PRESENT').toList();
          final hasGrades = _canManageRoster && (detail.gradingConfig.isNotEmpty || detail.customFields.isNotEmpty);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: .88,
            maxChildSize: .96,
            builder: (_, controller) => ListView(
              controller: controller,
              padding: const EdgeInsets.all(20),
              children: [
                Row(children: [
                  Expanded(child: Text('Skills & evaluations', style: Theme.of(sheetContext).textTheme.headlineSmall)),
                  IconButton(onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close_rounded)),
                ]),
                Text('${present.length} present student${present.length == 1 ? '' : 's'}'),
                const SizedBox(height: 16),
                if (_canManage) OutlinedButton.icon(
                  onPressed: _busy ? null : () async {
                    await _chooseEvaluationSetup();
                    if (mounted) updateSheet(() {});
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: Text(skills.isEmpty && !hasGrades ? 'Add prebuilt checklist or grading setup' : 'Add or change evaluation setup'),
                ),
                if (skills.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('Skills checklist', style: Theme.of(sheetContext).textTheme.titleLarge),
                  Text('${skills.length} skill${skills.length == 1 ? '' : 's'} ready to evaluate'),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy ? null : () async {
                      Navigator.pop(sheetContext);
                      await _groupGrade();
                    },
                    icon: const Icon(Icons.done_all_rounded),
                    label: const Text('Check or grade skills · Apply to all'),
                  ),
                ],
                if ((skills.isNotEmpty || hasGrades) && present.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text('Grade individual students', style: Theme.of(sheetContext).textTheme.titleLarge),
                  const Text('Open a student to grade each checklist item separately and record individual scores.'),
                  const SizedBox(height: 8),
                  for (final student in present)
                    Builder(builder: (context) {
                      final resultsBySkill = <String, String>{
                        for (final result in student.results)
                          result.requirementId: result.result,
                      };
                      final passed = skills.where((skill) =>
                        resultsBySkill[skill.id] == 'PASS').length;
                      final failed = skills.where((skill) =>
                        resultsBySkill[skill.id] == 'FAIL').length;
                      final remediation = skills.where((skill) =>
                        resultsBySkill[skill.id] == 'NEEDS_REMEDIATION').length;
                      final notGraded = skills.where((skill) {
                        final result = resultsBySkill[skill.id];
                        return result == null || result == 'NOT_EVALUATED';
                      }).length;
                      final notApplicable = skills.where((skill) =>
                        resultsBySkill[skill.id] == 'NOT_APPLICABLE').length;
                      final recordedCustomGrades = detail.customFields
                          .where((field) => field['appliesTo'] != 'ROSTER')
                          .map((field) {
                            final id = field['id']?.toString() ?? '';
                            final label = field['label']?.toString().trim() ?? '';
                            final value = student.customValues[id];
                            if (id.isEmpty || label.isEmpty || value == null ||
                                value.toString().trim().isEmpty) {
                              return '';
                            }
                            return '$label $value';
                          })
                          .where((value) => value.isNotEmpty);
                      Future<void> openGradeEditor() async {
                        final current = _detail;
                        if (current == null) return;
                        await _editCustomResults(current, student);
                        if (mounted) updateSheet(() {});
                      }
                      final summary = <String>[
                        if (skills.isNotEmpty) '$passed/${skills.length} passed',
                        if (failed > 0) '$failed failed',
                        if (remediation > 0) '$remediation remediation',
                        if (notGraded > 0) '$notGraded not graded',
                        if (notApplicable > 0) '$notApplicable N/A',
                        if (student.writtenScore != null) 'Written ${student.writtenScore}%',
                        if (student.ccfScore != null) 'CCF ${student.ccfScore}%',
                        ...recordedCustomGrades,
                      ].join(' · ');
                      return Card(
                        child: ListTile(
                          leading: const CircleAvatar(child: Icon(Icons.person_outline_rounded)),
                          title: Text(student.name),
                          subtitle: Text(
                            summary.isEmpty
                                ? (hasGrades
                                    ? 'No grade recorded · Tap the grade icon'
                                    : 'Tap to grade checklist')
                                : summary,
                            maxLines: 5,
                          ),
                          trailing: hasGrades
                              ? IconButton(
                                  tooltip: 'Record student grade',
                                  icon: const Icon(Icons.edit_note_rounded),
                                  onPressed: _busy ? null : openGradeEditor,
                                )
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: _busy
                              ? null
                              : () async {
                                  if (skills.isEmpty && hasGrades) {
                                    await openGradeEditor();
                                    return;
                                  }
                                  Navigator.pop(sheetContext);
                                  _jumpToMember(student, grading: true);
                                },
                        ),
                      );
                    }),
                ],
                if (skills.isEmpty && !hasGrades) ...[
                  const SizedBox(height: 24),
                  const Icon(Icons.assignment_add, size: 48),
                  const SizedBox(height: 8),
                  const Text('Add a prebuilt setup to begin evaluating students.', textAlign: TextAlign.center),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, _canManage),
                  child: Text(_canManage ? 'Continue to review' : 'Done'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (finished == true && mounted && _canManage) await _openReviewApprovalStep();
  }

  Future<void> _openReviewApprovalStep() async {
    if (_busy || _openingReviewApproval || !_canManage) return;
    setState(() => _openingReviewApproval = true);
    try {
      // Refresh the server state before choosing between review and approval.
      // This prevents a stale local status from leaving the closeout row on the
      // wrong action after a prior close or an interrupted approval request.
      final latest = await _api.getTrainingSheet(widget.classId);
      if (!mounted) return;
      _setDetail(latest);
      if (latest.status == 'COMPLETE') {
        if (latest.instructorApprovedAt == null) {
          await _approveTrainingSheet();
        } else {
          _showChecklistMessage('Training is already closed and instructor approved.');
        }
      } else {
        await _reviewAndFinish();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Unable to open review and instructor approval: $error');
      }
    } finally {
      if (mounted) setState(() => _openingReviewApproval = false);
    }
  }

  Future<void> _activateCloseoutStep(
    int index,
    DepartmentClassDetail detail, {
    required bool canRecordRmsEntry,
  }) async {
    switch (index) {
      case 0:
        await _openAttendanceStep();
        return;
      case 1:
        await _openSkillsStep();
        return;
      case 2:
        await _openReviewApprovalStep();
        return;
      case 3:
        if (detail.rmsStatus == 'RMS_ENTERED') {
          _showChecklistMessage('Department RMS entry is already recorded.');
        } else if (!canRecordRmsEntry) {
          _showChecklistMessage(
            'Only an authorized department administrator can record RMS entry.',
          );
        } else if (detail.rmsStatus != 'AWAITING_ENTRY') {
          _showChecklistMessage(
            'Instructor approval is required before RMS entry.',
          );
        } else {
          await _markRmsEntered();
        }
        return;
    }
  }

  Widget _closeoutChecklist(
    DepartmentClassDetail detail, {
    required bool canRecordRmsEntry,
  }) {
    final rosterAttendanceDone = detail.roster.isNotEmpty &&
        detail.roster.every((member) => member.attendance != 'REGISTERED');
    final skillsDone = rosterAttendanceDone && _skillDrafts.isEmpty &&
        detail.roster.where((member) => member.attendance == 'PRESENT')
            .every((member) => _studentComplete(detail, member));
    final reviewApprovalDone = detail.status == 'COMPLETE' &&
        detail.instructorApprovedAt != null;
    final rmsDone = detail.rmsStatus == 'RMS_ENTERED';
    final completed = <bool>[
      rosterAttendanceDone,
      skillsDone,
      reviewApprovalDone,
      rmsDone,
    ];
    final requiredIncomplete = <bool>[
      !rosterAttendanceDone,
      rosterAttendanceDone && !skillsDone,
      !reviewApprovalDone,
      reviewApprovalDone && !rmsDone,
    ];
    final labels = <String>[
      'Roster & attendance',
      'Skills & evaluations',
      'Review & instructor approval',
      'Department RMS entry',
    ];
    final readyCount = detail.roster
        .where((member) => _studentComplete(detail, member))
        .length;
    final descriptions = <String>[
      detail.roster.isEmpty
          ? 'Tap to add students or open QR sign-in'
          : rosterAttendanceDone
              ? '${detail.roster.length} registered · Attendance verified'
              : '${detail.roster.where((member) => member.attendance != 'REGISTERED').length}/${detail.roster.length} attendance recorded · Tap to update',
      skillsDone
          ? '$readyCount present students have required results recorded'
          : rosterAttendanceDone
              ? '$readyCount ready · Tap to grade required skills'
              : 'Complete roster and attendance first',
      reviewApprovalDone
          ? 'Training closed and instructor approved'
          : detail.status == 'COMPLETE'
              ? 'Tap to record instructor approval'
              : 'Review required items, close the sheet, then approve',
      rmsDone
          ? 'Department RMS entry recorded'
          : detail.rmsStatus == 'AWAITING_ENTRY' && canRecordRmsEntry
              ? 'Tap to record the department RMS entry'
              : detail.rmsStatus == 'AWAITING_ENTRY'
                  ? 'Waiting for an authorized department administrator'
                  : 'Available after instructor approval',
    ];
    final count = completed.where((value) => value).length;
    final error = Theme.of(context).colorScheme.error;
    return Card(child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Training sheet steps', style: Theme.of(context).textTheme.titleLarge),
        Text('$count of 4 complete'),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: count / 4),
        for (var i = 0; i < labels.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              completed[i]
                  ? Icons.check_circle
                  : requiredIncomplete[i]
                      ? Icons.error_outline_rounded
                      : Icons.radio_button_unchecked,
              color: completed[i]
                  ? Colors.green
                  : requiredIncomplete[i]
                      ? error
                      : null,
            ),
            title: Text(
              labels[i],
              style: requiredIncomplete[i] && !completed[i]
                  ? TextStyle(color: error, fontWeight: FontWeight.w700)
                  : null,
            ),
            subtitle: Text(
              descriptions[i],
              style: requiredIncomplete[i] && !completed[i]
                  ? TextStyle(color: error)
                  : null,
            ),
            trailing: i == 2 && _openingReviewApproval
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _busy || _openingReviewApproval
                ? null
                : () => _activateCloseoutStep(
                      i,
                      detail,
                      canRecordRmsEntry: canRecordRmsEntry,
                    ),
          ),
      ]),
    ));
  }


  @override
  Widget build(BuildContext context) {
    final detail = _detail; final student = _student;
    final mode = context.watch<AppModeController>();
    final canRecordRmsEntry = mode.isAdmin;
    final canManage = mode.isInstructor || mode.isAdmin;
    final canProctor = canManage || mode.isEvaluator;
    final fullProctor = canManage || (mode.isEvaluator &&
        mode.departmentLink != null && (detail?.proctorUserIds.contains(mode.departmentLink!.userId) ?? false));
    if (detail != null && (!canProctor || detail.status == 'CANCELLED')) {
      return Scaffold(
        appBar: AppBar(title: Text(detail.title)),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TrainingSheetHeaderCard(detail: detail),
          const ListTile(leading: Icon(Icons.lock_outline), title: Text('Read-only Training Sheet'),
            subtitle: Text('Only authorized training staff can change or approve this sheet.')),
          for (final member in detail.roster) Card(child: ListTile(
            title: Text(member.name),
            subtitle: Text('${member.attendance.replaceAll('_', ' ')} · ${_displayResult(detail, member).replaceAll('_', ' ')}'),
          )),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(detail?.title ?? 'Training Sheet'),
        actions: [
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Semantics(
                label: 'Finalizing Training Sheet',
                child: const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: detail == null ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)) : ListView(
      controller: _detailScrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
      if (canManage) _closeoutChecklist(detail, canRecordRmsEntry: canRecordRmsEntry)
      else Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Assigned proctor evaluations', style: TextStyle(fontWeight: FontWeight.w800)),
          const Text('Only approved, assigned proctors can submit results. Training leadership manages setup and final approval.'),
          if (detail.status != 'COMPLETE') ...[
            FilledButton.icon(onPressed: _busy ? null : _openSkillsStep, icon: const Icon(Icons.fact_check_outlined), label: const Text('Open skills & evaluations')),
            if (fullProctor) OutlinedButton.icon(onPressed: _busy ? null : _openAttendanceStep, icon: const Icon(Icons.people_alt_outlined), label: const Text('Roster & attendance')),
          ],
        ],
      ))),
      if (_skillDrafts.isNotEmpty || _draftSaveFailed)
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_draftSaveFailed
                ? 'Unfinished selections could not be saved on this device. Do not leave until submitted or rechecked.'
                : '${_skillDrafts.length} unfinished skill selection(s) saved on this device. Submit to make them official.',
              style: TextStyle(color: _draftSaveFailed ? Theme.of(context).colorScheme.error : null)),
            if (_skillDrafts.any((draft) => !draft.appliesTo(detail) || !draft.matchesRevision(detail)))
              const Text('The roster or official results have changed. Review and re-select the affected results before submitting.'),
            if (_skillDrafts.isNotEmpty)
              TextButton(onPressed: _busy ? null : _discardSkillDrafts, child: const Text('Discard unfinished selections')),
          ],
        ))),
      TextButton.icon(
        onPressed: () => setState(() => _showAdditionalDetails = !_showAdditionalDetails),
        icon: Icon(_showAdditionalDetails ? Icons.expand_less_rounded : Icons.more_horiz_rounded),
        label: Text(_showAdditionalDetails ? 'Hide class details and tools' : 'More class details and tools'),
      ),
      if (_showAdditionalDetails) ...[
      const SizedBox(height: 10),
      TrainingSheetHeaderCard(detail: detail),
      const SizedBox(height: 10),
      if (canManage) TrainingSheetTimeHoursCard(detail: detail, onEditTimes: _busy ? () {} : () async { await _editTrainingDocumentation(); }),
      const SizedBox(height: 10),
      Consumer<DepartmentInboxController>(builder:(context,sync,_) {
        final waiting=sync.syncState==DepartmentSyncState.waitingToUpload;
        final failed=sync.syncState==DepartmentSyncState.failed;
        if(!waiting&&!failed)return const SizedBox.shrink();
        return Card(child:Padding(padding:const EdgeInsets.all(12),child:Row(children:[
          Icon(waiting?Icons.cloud_upload_outlined:Icons.cloud_off_outlined),
          const SizedBox(width:10),
          Expanded(child:Text(waiting?'Waiting to Sync — saved field changes will retry; skill conflicts require instructor review.':'Sync Failed — saved field changes remain on this device. Review offline skill results before closeout.')),
          TextButton(onPressed:()=>sync.refresh(),child:const Text('Retry')),
        ])));
      }),

      if (canManage && _showAdditionalDetails) Builder(builder: (context) {
        final statusTone = detail.status == 'COMPLETE'
            ? (detail.instructorApprovedAt != null ? FireOpsSemanticColors.green : FireOpsSemanticColors.amber)
            : (detail.roster.isEmpty ? FireOpsSemanticColors.amber : FireOpsSemanticColors.blue);

        String title;
        String subtitle;
        VoidCallback? primary;
        String primaryLabel;
        IconData primaryIcon;
        final secondary = <Widget>[];

        if (detail.status != 'COMPLETE' && detail.roster.isEmpty) {
          title = 'Next action: Start roster';
          subtitle = 'Show QR for self-registration or add students manually.';
          primary = _busy ? null : _openAttendanceStep;
          primaryLabel = 'Open roster & attendance';
          primaryIcon = Icons.people_alt_outlined;
        } else if (detail.status != 'COMPLETE' && detail.roster.any((m) => m.attendance == 'REGISTERED')) {
          title = 'Next action: Attendance';
          subtitle = 'Confirm attendance for every student (present/absent).';
          primary = _busy ? null : _openAttendanceStep;
          primaryLabel = 'Open roster & attendance';
          primaryIcon = Icons.people_alt_outlined;
        } else if (detail.status != 'COMPLETE' && (_skillDrafts.isNotEmpty || detail.roster.any((m) => m.attendance == 'PRESENT' && !_studentComplete(detail, m)))) {
          title = 'Next action: Skill evaluations';
          subtitle = 'Grade required skills for present students.';
          primary = _busy ? null : _openSkillsStep;
          primaryLabel = 'Open skills & evaluations';
          primaryIcon = Icons.fact_check_outlined;
        } else if (detail.status != 'COMPLETE') {
          title = 'Next action: Review & approve';
          subtitle = 'Review the recorded training. Complete any missing documentation before approval.';
          primary = _busy ? null : _openReviewApprovalStep;
          primaryLabel = 'Review & instructor approval';
          primaryIcon = Icons.rate_review_outlined;
        } else if (detail.rmsStatus == 'NOT_READY') {
          title = 'Next action: Instructor approval';
          subtitle = 'Review the completed sheet and approve as the instructor.';
          primary = _busy ? null : _approveTrainingSheet;
          primaryLabel = 'Instructor approve';
          primaryIcon = Icons.approval_outlined;
        } else if (detail.rmsStatus == 'AWAITING_ENTRY' && canRecordRmsEntry) {
          title = 'Next action: RMS entry';
          subtitle = 'Record RMS entry once your department’s record is complete.';
          primary = _busy ? null : _markRmsEntered;
          primaryLabel = 'Mark RMS entered';
          primaryIcon = Icons.fact_check_outlined;
        } else {
          title = 'Status: RMS entry pending';
          subtitle = 'Waiting for an authorized department administrator to record RMS entry.';
          primary = null;
          primaryLabel = '—';
          primaryIcon = Icons.hourglass_bottom_rounded;
        }

        return TrainingSheetNextActionCard(
          title: title,
          subtitle: subtitle,
          primaryAction: primary,
          primaryLabel: primaryLabel,
          primaryIcon: primaryIcon,
          secondaryActions: secondary,
          statusTone: statusTone,
        );
      }),
      if (_error != null)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
            ),
          ),
        ),
      if (detail.ceCredits.isNotEmpty || detail.gradingConfig.isNotEmpty)
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Template requirements', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          if (detail.ceCredits.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('CE hours: ${detail.ceCredits.map((item) => '${item['hours']} hr ${item['category']}').join(' · ')}')),
          if (detail.gradingConfig.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Required scores: ${[
            if (detail.gradingConfig['writtenTestEnabled'] == true) 'Written test${detail.gradingConfig['writtenTestPassPercent'] != null ? ' ≥${detail.gradingConfig['writtenTestPassPercent']}%' : ''}',
            if (detail.gradingConfig['ccfEnabled'] == true) 'CCF${detail.gradingConfig['ccfPassPercent'] != null ? ' ≥${detail.gradingConfig['ccfPassPercent']}%' : ''}',
          ].join(' · ').isEmpty ? 'None' : [
            if (detail.gradingConfig['writtenTestEnabled'] == true) 'Written test${detail.gradingConfig['writtenTestPassPercent'] != null ? ' ≥${detail.gradingConfig['writtenTestPassPercent']}%' : ''}',
            if (detail.gradingConfig['ccfEnabled'] == true) 'CCF${detail.gradingConfig['ccfPassPercent'] != null ? ' ≥${detail.gradingConfig['ccfPassPercent']}%' : ''}',
          ].join(' · ')}')),
        ]))),
      if (_showAdditionalDetails) Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('TRAINING SHEET WORKFLOW', style: Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(
              detail.status != 'COMPLETE'
                  ? '1  Roster / QR   →   2  Attendance & skills   →   3  Review & close   →   4  Instructor approve'
                  : detail.rmsStatus == 'NOT_READY'
                      ? 'Roster and results are closed. Review the completed sheet, then approve it as the instructor.'
                      : detail.rmsStatus == 'AWAITING_ENTRY'
                          ? 'Instructor work complete. This Training Sheet is now waiting for the department RMS-entry step.'
                          : 'Training Sheet complete. RMS entry has been recorded.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ]),
        ),
      ),
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Live class progress', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text('${detail.roster.where((member) => member.attendance != 'REGISTERED').length}/${detail.roster.length} attendance recorded'),
          const SizedBox(height: 6),
          Text('${detail.roster.where((member) => _studentComplete(detail, member)).length}/${detail.roster.where((member) => member.attendance == 'PRESENT').length} present students ready'),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: detail.roster.isEmpty ? 0 : detail.roster.where((member) => _missingFor(detail, member).isEmpty).length / detail.roster.length),
        ],
      ))),
      const SizedBox(height: 10),
      // Keep secondary class tools accessible without competing with Next step.
      if (canManage && detail.status != 'COMPLETE')
        ExpansionTile(
          title: const Text('More class actions'),
          initiallyExpanded: false,
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: _busy ? null : _showQr, icon: const Icon(Icons.qr_code_2_rounded), label: const Text('QR sign-in')),
              OutlinedButton.icon(onPressed: _busy ? null : _addStudents, icon: const Icon(Icons.person_add_alt_1_outlined), label: const Text('Add students')),
              OutlinedButton.icon(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh roster')),
              OutlinedButton.icon(onPressed: _busy ? null : _reviewPendingSkillSync,
                  icon: const Icon(Icons.sync_problem_outlined),
                  label: const Text('Review offline skill results')),
              OutlinedButton.icon(onPressed: _busy || detail.roster.isEmpty ? null : _groupGrade, icon: const Icon(Icons.fact_check_outlined), label: const Text('Group grade')),
              OutlinedButton.icon(onPressed: _busy || detail.roster.isEmpty ? null : _reviewAndFinish, icon: const Icon(Icons.rate_review_outlined), label: const Text('Review & Finish')),
            ]),
          ],
        ),
      if (detail.status == 'COMPLETE') ...[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  detail.rmsStatus == 'RMS_ENTERED'
                      ? Icons.task_alt_rounded
                      : detail.rmsStatus == 'AWAITING_ENTRY'
                          ? Icons.assignment_late_outlined
                          : Icons.verified_rounded,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    detail.rmsStatus == 'RMS_ENTERED'
                        ? 'Training approved and RMS entry recorded.'
                        : detail.rmsStatus == 'AWAITING_ENTRY'
                            ? 'Instructor approved — RMS Actions Needed.'
                            : 'Training closed — instructor approval is still required.',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (canManage && detail.rmsStatus == 'NOT_READY')
              FilledButton.icon(
                onPressed: _busy ? null : _approveTrainingSheet,
                icon: const Icon(Icons.approval_outlined),
                label: const Text('Instructor Approve'),
              ),
            if (detail.rmsStatus == 'AWAITING_ENTRY' && canRecordRmsEntry)
              FilledButton.icon(
                onPressed: _busy ? null : _markRmsEntered,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Mark RMS Entered'),
              ),
            if (detail.rmsStatus == 'AWAITING_ENTRY' && !canRecordRmsEntry)
              const Chip(
                avatar: Icon(Icons.forward_to_inbox_outlined, size: 18),
                label: Text('Sent to RMS Actions Needed'),
              ),
            if (canManage) OutlinedButton.icon(
              onPressed: _busy ? null : _repeatTraining,
              icon: const Icon(Icons.replay_rounded),
              label: const Text('Repeat Training'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _exportCsv,
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('Export CSV for RMS'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _printTrainingRecord,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF / Print Record'),
            ),
          ],
        ),
      ],
      if (mode.isAdmin)
        ExpansionTile(
          title: const Text('Optional: Connect to Task Book'),
          initiallyExpanded: false,
          children: [
            ClassTaskBookLinkCard(detail: detail, onAssigned: () {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Task Book assignments updated.')));
            }),
          ],
        ),
      ExpansionTile(
        title: const Text('Roster tools'),
        initiallyExpanded: false,
        children: [
          Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Attendance tools', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Confirm attendance and filter the roster to find members who still need attention.'),
          const SizedBox(height: 10),
          const Text('Attendance tools. Skills and grading are available from the guided closeout list above.'),
          if (fullProctor && !_showGrading && detail.status != 'COMPLETE' &&
              detail.roster.any((m) => m.attendance == 'REGISTERED'))
            OutlinedButton.icon(
              onPressed: _busy ? null : _confirmRosterAttendance,
              icon: const Icon(Icons.done_all_rounded),
              label: Text('Confirm ${detail.roster.where((m) => m.attendance == 'REGISTERED').length} registered attendees'),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show only members needing attention'),
            value: _missingOnly,
            onChanged: (value) => setState(() => _missingOnly = value ?? false),
          ),
        ],
          )),
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          '${detail.roster.where((m) => m.attendance != 'REGISTERED').length} of ${detail.roster.length} attendance recorded · '
          '${detail.roster.where((m) => _studentComplete(detail, m)).length} of ${detail.roster.length} ready',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
      Row(
        key: _rosterSectionKey,
        children: [
        Expanded(child: Text('Roster', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
        Text('${detail.roster.where((item) => _studentComplete(detail, item)).length}/${detail.roster.length} ready', style: Theme.of(context).textTheme.labelLarge),
      ]),
      const SizedBox(height: 8),
      if (fullProctor && detail.status != 'COMPLETE' && detail.roster.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : () => setState(() {
              _selectAttendance = !_selectAttendance;
              if (!_selectAttendance) _selectedAttendanceIds.clear();
            }),
            icon: Icon(_selectAttendance ? Icons.close : Icons.checklist_rounded),
            label: Text(_selectAttendance ? 'Cancel selection' : 'Select attendance'),
          ),
          if (_selectAttendance) ...[
            TextButton(
              onPressed: _busy ? null : () => setState(() {
                final pending = detail.roster.where((member) => member.attendance == 'REGISTERED');
                if (_selectedAttendanceIds.length == pending.length) {
                  _selectedAttendanceIds.clear();
                } else {
                  _selectedAttendanceIds.addAll(pending.map((member) => member.id));
                }
              }),
              child: const Text('Select pending'),
            ),
            FilledButton(
              onPressed: _busy || _selectedAttendanceIds.isEmpty ? null : _confirmSelectedAttendance,
              child: Text('Confirm ${_selectedAttendanceIds.length} present'),
            ),
          ],
        ]),
      if (detail.roster.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Text('No members registered yet. Share the training QR code to build the roster.'),
        )
      else
        Card(
          child: Column(
            children: [
              for (final item in detail.roster.where((item) => !_missingOnly || _missingFor(detail, item).isNotEmpty))
                Builder(builder: (context) {
                  final selected = item.id == _studentId;
                  final complete = _studentComplete(detail, item);
                  final displayedResult = _displayResult(detail, item);
                  final failed = displayedResult == 'FAIL';
                  final needsRemediation = displayedResult == 'REMEDIATION';
                  return ListTile(
                    selected: selected,
                    selectedTileColor: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.45),
                    leading: _selectAttendance && item.attendance == 'REGISTERED'
                        ? Checkbox(
                            value: _selectedAttendanceIds.contains(item.id),
                            onChanged: _busy ? null : (checked) => setState(() {
                              if (checked == true) {
                                _selectedAttendanceIds.add(item.id);
                              } else {
                                _selectedAttendanceIds.remove(item.id);
                              }
                            }),
                          )
                        : Icon(
                            failed
                                ? Icons.cancel_rounded
                                : needsRemediation
                                    ? Icons.warning_amber_rounded
                                    : complete
                                        ? Icons.check_circle_rounded
                                        : Icons.person_outline_rounded,
                            color: failed
                                ? Theme.of(context).colorScheme.error
                                : needsRemediation
                                    ? Colors.orange
                                    : complete
                                        ? Colors.green
                                        : null,
                          ),
                    title: Text('${item.name}${item.membershipId == null ? ' · Guest' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      '${item.attendance.replaceAll('_', ' ')} · ${_recordedRequiredCount(detail, item)}/${_requiredSkillCount(detail)} required results recorded · Result: ${displayedResult.replaceAll('_', ' ')}'
                      '${_missingFor(detail, item).isEmpty ? '' : '\\nNeeds: ${_missingFor(detail, item)}'}',
                    ),
                    trailing: Icon(selected ? Icons.keyboard_arrow_down_rounded : Icons.chevron_right_rounded),
                    onTap: () => setState(() {
                      if (_selectAttendance && item.attendance == 'REGISTERED') {
                        if (!_selectedAttendanceIds.add(item.id)) _selectedAttendanceIds.remove(item.id);
                      } else {
                        _studentId = item.id;
                      }
                    }),
                    // Attendance stays individually attributable; no implicit passes.
                    isThreeLine: false,
                  );
                }),
            ],
          ),
        ),
      if (detail.status != 'COMPLETE' && detail.roster.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Text('Tap a member to edit. Attendance can also be recorded below.',
              style: Theme.of(context).textTheme.bodySmall),
        ),
      const SizedBox(height: 10),
      if (detail.status != 'COMPLETE' && detail.roster.isNotEmpty && detail.roster.any((item) => !_studentComplete(detail, item)))
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.pending_actions_rounded),
                const SizedBox(width: 10),
                Expanded(child: Text(
                  '${detail.roster.where((item) => !_studentComplete(detail, item)).length} member(s) still need attendance or required skill results before the sheet is ready to finish.',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                )),
              ]),
            ),
          ),
        ),
      if (student != null && (!_missingOnly || _missingFor(detail, student).isNotEmpty)) ...[
        const SizedBox(height: 12),
        Card(
          key: _memberEditorKey,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              CircleAvatar(child: Text(student.name.trim().isEmpty ? '?' : student.name.trim().substring(0, 1).toUpperCase())),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(student.name, style: const TextStyle(fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                Text('${student.attendance.replaceAll('_', ' ')} · ${_recordedRequiredCount(detail, student)}/${_requiredSkillCount(detail)} required results recorded · Result: ${_displayResult(detail, student).replaceAll('_', ' ')}'),
              ])),
              IconButton(tooltip: 'Next member', onPressed: _nextStudent, icon: const Icon(Icons.arrow_forward_rounded)),
            ]),
          ),
        ),
        if (fullProctor && _showGrading && (detail.customFields.isNotEmpty || detail.gradingConfig.isNotEmpty)) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy || detail.status == 'COMPLETE' ? null : () => _editCustomResults(detail, student),
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(detail.gradingConfig.isNotEmpty && detail.customFields.isEmpty ? 'Record required scores' : 'Template-specific student results'),
          ),
        ],
        if (!_showGrading && fullProctor) ...[
        const SizedBox(height: 10),
        if (detail.status != 'COMPLETE')
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final status in const ['PRESENT', 'ABSENT', 'EXCUSED'])
              ChoiceChip(
                label: Text(status == 'PRESENT' ? 'Present' : status == 'ABSENT' ? 'Absent' : 'Excused'),
                selected: student.attendance == status,
                onSelected: _busy ? null : (_) => _setRosterAttendance(student, status),
              ),
          ]),
        const SizedBox(height: 10), DropdownButtonFormField<String>(key: ValueKey(student.id), initialValue: student.attendance, decoration: const InputDecoration(labelText: 'Attendance'), items: const ['REGISTERED', 'PRESENT', 'ABSENT', 'EXCUSED'].map((value) => DropdownMenuItem(value: value, child: Text(value))).toList(), onChanged: _busy || detail.status == 'COMPLETE' ? null : (value) async { if (value == null) return; setState(() => _busy = true); try { final saved=await _api.updateClassStudentDurable(classId:detail.id,enrollmentId:student.id,attendance:value); if(saved.detail!=null){_setDetail(saved.detail!); _nextStudent();} if(saved.queued&&context.mounted){context.read<DepartmentInboxController>().submissionQueued();ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Waiting to Sync — attendance saved safely on this device.')));} } catch(e) { if (mounted) setState(() => _error = e.toString()); } finally { if (mounted) setState(() => _busy = false); } }),
        ] else ...[
        const SizedBox(height: 10),
        Text('Select each observed result, including failures or remediation, then submit once. Unfinished selections save on this device; they are not official results.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy || detail.status == 'COMPLETE' || (_draftSkillResults[student.id]?.isEmpty ?? true)
            ? null : () => _submitSkillDrafts(student),
          icon: const Icon(Icons.send_rounded),
          label: Text('Submit ${_draftSkillResults[student.id]?.length ?? 0} results'),
        ),
        const SizedBox(height: 18),
        ...detail.sections.map((section) => Card(margin: const EdgeInsets.only(bottom: 14), clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: double.infinity, padding: const EdgeInsets.all(14), color: Theme.of(context).colorScheme.surfaceContainerHighest, child: Text(section.title, style: const TextStyle(fontWeight: FontWeight.w900))),
          ...section.skills.map((skill) { DepartmentClassSkillResult? recorded; for (final item in student.results) { if (item.requirementId == skill.id) recorded = item; } return Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(skill.title, style: const TextStyle(fontWeight: FontWeight.w800))), Chip(label: Text((recorded?.result ?? 'NOT_EVALUATED').replaceAll('_', ' ')))]),
            if (skill.description.isNotEmpty) Text(skill.description), if (recorded != null) Padding(padding: const EdgeInsets.only(top: 5), child: Text('${recorded.evaluatorName}${recorded.notes.isEmpty ? '' : ' · ${recorded.notes}'}', style: Theme.of(context).textTheme.bodySmall)),
            const SizedBox(height: 8),
            Wrap(spacing: 7, runSpacing: 7, children: [
              for (final choice in const ['PASS', 'FAIL', 'NEEDS_REMEDIATION'])
                ChoiceChip(
                  label: Text(choice == 'NEEDS_REMEDIATION' ? 'Remediation' : choice == 'NOT_APPLICABLE' ? 'N/A' : choice == 'PASS' ? 'Pass' : 'Fail'),
                  selected: _draftSkillResults[student.id]?[skill.id] == choice,
                  onSelected: _busy || detail.status == 'COMPLETE' || student.attendance != 'PRESENT'
                    ? null : (_) => _stageSkill(student, skill, choice),
                ),
            ]),
            if (_draftSkillResults[student.id]?.containsKey(skill.id) == true)
              Text(_draftSaveFailed ? 'Selected — not saved or submitted' : 'Saved on device — not submitted', style: const TextStyle(fontWeight: FontWeight.w700)),

          ])); }),
        ]))),
        ],
      ],
      ],
    ]));
  }
}

class Updated {
}
