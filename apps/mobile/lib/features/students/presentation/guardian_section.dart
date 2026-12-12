import 'package:flutter/material.dart';
import '../data/guardian_repository.dart';
import '../data/student_repository.dart';

class GuardianSection extends StatefulWidget {
  const GuardianSection({super.key,required this.source,required this.instituteId,
    required this.studentId,required this.canManage,required this.isOwner,
    this.onChanged});
  final GuardianSource source;
  final String instituteId,studentId;
  final bool canManage,isOwner;
  final VoidCallback? onChanged;
  @override
  State<GuardianSection> createState()=>_GuardianSectionState();
}

class _GuardianData {
  const _GuardianData(this.guardians,this.links);
  final List<Guardian> guardians;
  final List<GuardianLink> links;
}
class _GuardianSectionState extends State<GuardianSection> {
  late Future<_GuardianData> _future;
  bool _busy=false;
  String _message='';
  int _version=0;
  @override
  void initState(){super.initState();_future=_load();}
  Future<_GuardianData> _load() async {
    final guardians=await widget.source.guardians(widget.instituteId);
    final links=await widget.source.links(widget.instituteId,widget.studentId);
    return _GuardianData(guardians,links);
  }
  void _refresh(){final v=++_version;setState(()=>_future=_load().then((data){
    if(!mounted||v!=_version)throw StateError('Stale guardian data');
    return data;
  }));}
  @override
  void didUpdateWidget(covariant GuardianSection old) {
    super.didUpdateWidget(old);
    if(old.studentId!=widget.studentId||old.instituteId!=widget.instituteId||
      old.source!=widget.source){_message='';_refresh();}
  }
  @override
  void dispose(){_version++;super.dispose();}
  Future<void> _mutate(Future<void> Function() action) async {
    if(_busy||!widget.canManage)return;
    setState((){_busy=true;_message='';});
    String message;
    try{await action();message='Guardian records updated.';}
    catch(e){message=guardianError(e);}
    if(!mounted)return;
    setState((){_busy=false;_message=message;});
    _refresh();
    widget.onChanged?.call();
  }
  Future<void> _edit([Guardian? guardian]) async {
    if(!widget.canManage||_busy)return;
    final details=await showDialog<GuardianDetail>(context:context,
      builder:(_)=>GuardianForm(guardian:guardian));
    if(!mounted||details==null)return;
    await _mutate(() async{
      await widget.source.save(widget.instituteId,details,id:guardian?.id);
    });
  }
  Future<void> _link(_GuardianData data) async {
    if(!widget.canManage||_busy)return;
    final input=await showDialog<_LinkInput>(context:context,
      builder:(_)=>GuardianLinkForm(guardians:data.guardians.where((g)=>g.active).toList()));
    if(!mounted||input==null)return;
    await _mutate(()=>widget.source.link(widget.instituteId,widget.studentId,input.id,
      relationship:input.relationship,primary:input.primary));
  }
  Future<bool> _confirm(String title,String message) async {
    final ok=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:Text(title),content:Text(message),actions:[
        TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Confirm')),
      ]));
    return mounted&&ok==true;
  }
  Future<void> _unlink(GuardianLink link) async {
    if(!await _confirm('Unlink guardian?',
      'This soft-deactivates the student relationship but preserves history. Revoke any active recipient selections for this guardian first.')) { return; }
    await _mutate(()=>widget.source.unlink(widget.instituteId,widget.studentId,link.guardianId));
  }
  Future<void> _archive(Guardian guardian) async {
    if(!widget.isOwner||!widget.canManage) { return; }
    if(!await _confirm('Archive guardian?',
      'Unlink this guardian from all students and revoke active notification recipients first. The record and history remain.')) { return; }
    await _mutate(()=>widget.source.archive(widget.instituteId,guardian.id));
  }
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Divider(),
    Row(children:[
      Expanded(child:Text('Guardians',style:Theme.of(context).textTheme.titleLarge)),
      IconButton(tooltip:'Refresh guardians',onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh))
    ]),
    const Text('Guardian contacts may be shared across siblings. Notification permissions are configured separately.'),
    if(_message.isNotEmpty)Text(_message),
    if(_busy)const LinearProgressIndicator(),
    FutureBuilder<_GuardianData>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done) { return const Center(child:CircularProgressIndicator()); }
      if(snapshot.hasError||!snapshot.hasData) { return Column(children:[
        const Text('Unable to load guardian relationships.'),
        TextButton(onPressed:_refresh,child:const Text('Retry guardians'))]); }
      final data=snapshot.requireData;
      final byId={for(final g in data.guardians)g.id:g};
      final linked=data.links.where((l)=>l.active).toList();
      final history=data.links.where((l)=>!l.active).toList();
      final linkedIds=data.links.where((l)=>l.active).map((l)=>l.guardianId).toSet();
      final unlinked=data.guardians.where((g)=>g.active&&!linkedIds.contains(g.id)).toList();
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(widget.canManage)...[
          FilledButton.icon(onPressed:_busy?null:()=>_link(data),
            icon:const Icon(Icons.link),label:const Text('Link existing guardian')),
          OutlinedButton.icon(onPressed:_busy?null:()=>_edit(),
            icon:const Icon(Icons.person_add_alt),label:const Text('Create guardian')),
        ],
        if(linked.isEmpty)const Text('No active guardian relationships.'),
        for(final link in linked)
          _guardianTile(link,byId[link.guardianId]),
        if(widget.isOwner&&widget.canManage&&unlinked.isNotEmpty)...[
          ExpansionTile(title:const Text('Unlinked guardians in institute'),children:[
            for(final g in unlinked)ListTile(title:Text(g.name),subtitle:Text(g.phone),
              trailing:TextButton(onPressed:_busy?null:()=>_archive(g),
                child:const Text('Archive'))),
          ]),
        ],
        if(history.isNotEmpty)...[
          Padding(padding:const EdgeInsets.only(top:8),child:Text('Inactive relationship history',
            style:Theme.of(context).textTheme.titleMedium)),
          for(final link in history)
            ListTile(title:Text(byId[link.guardianId]?.name??'Guardian unavailable'),
              subtitle:Text('Inactive · ${link.relationship}')),
        ],
      ]);
    })
  ]);
  Widget _guardianTile(GuardianLink link,Guardian? guardian)=>Card(child:Column(children:[
    ListTile(title:Text(guardian?.name??'Guardian unavailable'),
      subtitle:Text('${link.relationship.isEmpty?'Relationship unspecified':link.relationship}'
        '${link.primary?' · Primary':''}\n'
        '${guardian?.phone.isNotEmpty==true?guardian!.phone:'No phone'}'
        '${guardian?.email.isNotEmpty==true?' · ${guardian!.email}':''}')),
    if(widget.canManage&&guardian!=null)...[
      Wrap(spacing:8,children:[
        TextButton(onPressed:_busy?null:()=>_edit(guardian),child:const Text('Edit guardian')),
        TextButton(onPressed:_busy?null:()=>_unlink(link),child:const Text('Unlink')),
        TextButton(onPressed:_busy?null:() async {
          final input=await showDialog<_LinkInput>(context:context,builder:(_)=>
            GuardianLinkForm(guardians:[guardian],existing:link));
          if(!mounted||input==null)return;
          await _mutate(()=>widget.source.link(widget.instituteId,widget.studentId,
            link.guardianId,relationship:input.relationship,primary:input.primary));
        },child:const Text('Edit relationship')),
        if(widget.isOwner)TextButton(onPressed:_busy?null:()=>_archive(guardian),
          child:const Text('Archive guardian')),
      ]),
    ]
  ]));
}

class GuardianForm extends StatefulWidget {
  const GuardianForm({super.key,this.guardian});
  final Guardian? guardian;
  @override
  State<GuardianForm> createState()=>_GuardianFormState();
}
class _GuardianFormState extends State<GuardianForm> {
  final _key=GlobalKey<FormState>();
  late final _name=TextEditingController(text:widget.guardian?.name);
  late final _phone=TextEditingController(text:widget.guardian?.phone);
  late final _email=TextEditingController(text:widget.guardian?.email);
  @override
  void dispose(){_name.dispose();_phone.dispose();_email.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text(widget.guardian==null?'Create guardian':'Edit guardian'),
    content:SizedBox(width:420,child:Form(key:_key,child:Column(
      mainAxisSize:MainAxisSize.min,children:[
        TextFormField(controller:_name,decoration:const InputDecoration(labelText:'Full name *'),
          validator:(v)=>(v??'').trim().isEmpty||(v??'').trim().runes.length>200
            ?'Enter 1–200 characters.':null),
        TextFormField(controller:_phone,decoration:const InputDecoration(labelText:'Phone (optional)'),
          validator:(v)=>validPhone(v??'')?null:'Invalid phone.'),
        TextFormField(controller:_email,decoration:const InputDecoration(labelText:'Email (optional)'),
          validator:(v)=>validEmail(v??'')?null:'Invalid email.'),
        const Padding(padding:EdgeInsets.only(top:12),
          child:Text('Contact updates can be blocked while active notification recipients reference this guardian.')),
      ]))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(!_key.currentState!.validate())return;
        Navigator.pop(context,GuardianDetail(_name.text,_phone.text,_email.text));
      },child:const Text('Save guardian')),
    ]);
}

class _LinkInput {
  const _LinkInput(this.id,this.relationship,this.primary);
  final String id,relationship;
  final bool primary;
}
class GuardianLinkForm extends StatefulWidget {
  const GuardianLinkForm({super.key,required this.guardians,this.existing});
  final List<Guardian> guardians;
  final GuardianLink? existing;
  @override
  State<GuardianLinkForm> createState()=>_GuardianLinkFormState();
}
class _GuardianLinkFormState extends State<GuardianLinkForm> {
  String? _id;
  late final _relationship=TextEditingController(text:widget.existing?.relationship??'Parent');
  late bool _primary=widget.existing?.primary??false;
  @override
  void initState(){super.initState();_id=widget.existing?.guardianId;}
  @override
  void dispose(){_relationship.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text(widget.existing==null?'Link guardian':'Edit relationship'),
    content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
      InputDecorator(decoration:const InputDecoration(labelText:'Active guardian'),
        child:DropdownButtonHideUnderline(child:DropdownButton<String>(
          value:_id,isExpanded:true,hint:const Text('Select guardian'),
          items:[for(final g in widget.guardians)DropdownMenuItem(value:g.id,
            child:Text(g.name,overflow:TextOverflow.ellipsis))],
          onChanged:widget.existing!=null?null:(v)=>setState(()=>_id=v)))),
      TextField(controller:_relationship,decoration:const InputDecoration(labelText:'Relationship')),
      CheckboxListTile(value:_primary,title:const Text('Primary guardian'),
        subtitle:const Text('Only one active primary guardian per student.'),
        onChanged:(v)=>setState(()=>_primary=v??false)),
    ])),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(_id==null||validateRelationship(_relationship.text)!=null)return;
        Navigator.pop(context,_LinkInput(_id!,_relationship.text,_primary));
      },child:const Text('Save link')),
    ]);
}
