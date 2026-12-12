import 'package:flutter/material.dart';
import '../data/guardian_repository.dart';
import '../data/recipient_repository.dart';

class RecipientSection extends StatefulWidget {
  const RecipientSection({super.key,required this.source,required this.guardians,
    required this.instituteId,required this.studentId,required this.canManage});
  final RecipientSource source;
  final GuardianSource guardians;
  final String instituteId,studentId;
  final bool canManage;
  @override
  State<RecipientSection> createState()=>_RecipientSectionState();
}

class _RecipientData {
  const _RecipientData(this.records,this.guardians,this.links);
  final List<RecipientRecord> records;
  final List<Guardian> guardians;
  final List<GuardianLink> links;
}
class _RecipientSectionState extends State<RecipientSection> {
  late Future<_RecipientData> _future;
  bool _busy=false;
  String _message='';
  int _generation=0;
  @override
  void initState(){super.initState();_refresh(notify:false);}
  Future<_RecipientData> _load() async {
    final records=await widget.source.load(widget.instituteId,widget.studentId);
    final guardians=await widget.guardians.guardians(widget.instituteId);
    final links=await widget.guardians.links(widget.instituteId,widget.studentId);
    return _RecipientData(records,guardians,links);
  }
  void _refresh({bool notify=true}) {
    final generation=++_generation;
    _future=_load().then((value){
      if(!mounted||_generation!=generation) { throw StateError('Stale recipient data'); }
      return value;
    });
    if(notify&&mounted) { setState((){}); }
  }
  @override
  void didUpdateWidget(covariant RecipientSection old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.studentId!=widget.studentId||
      old.source!=widget.source||old.guardians!=widget.guardians){
      _message='';
      _refresh();
    }
  }
  @override
  void dispose(){_generation++;super.dispose();}
  Future<void> _configure(_RecipientData data,String purpose) async {
    if(_busy||!widget.canManage) { return; }
    final activeGuardians=data.links.where((l)=>l.active)
      .map((l)=>data.guardians.where((g)=>g.id==l.guardianId&&g.active))
      .expand((v)=>v).toList();
    final selection=await showDialog<RecipientChoice>(context:context,builder:(_)=>
      RecipientForm(purpose:purpose,guardians:activeGuardians));
    if(!mounted||selection==null) { return; }
    await _mutate(()=>widget.source.configure(widget.instituteId,widget.studentId,selection));
  }
  Future<void> _revoke(RecipientRecord record) async {
    if(_busy||!widget.canManage) { return; }
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Revoke notification recipient?'),
      content:Text('Revoke the current ${record.purpose} recipient? This keeps a historical record and does not send a message.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Revoke'))]));
    if(!mounted||confirmed!=true) { return; }
    await _mutate(()=>widget.source.revoke(widget.instituteId,record.id));
  }
  Future<void> _mutate(Future<void> Function() action) async {
    if(_busy||!widget.canManage) { return; }
    setState((){_busy=true;_message='';});
    String feedback;
    try{
      await action();
      feedback='Recipient selection saved. No notification was sent.';
    }catch(error){
      feedback=recipientError(error);
    }
    if(!mounted) { return; }
    setState((){_busy=false;_message=feedback;});
    _refresh();
  }
  @override
  Widget build(BuildContext context)=>Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Divider(),
      Row(children:[
        Expanded(child:Text('Notification recipients',style:Theme.of(context).textTheme.titleLarge)),
        IconButton(tooltip:'Refresh recipients',onPressed:_busy?null:_refresh,
          icon:const Icon(Icons.refresh)),
      ]),
      const Text('Selections record intended recipients and permission evidence. '
        'They do not send notifications. Contact verification is an administrator attestation, not an OTP.'),
      if(_message.isNotEmpty)Text(_message),
      if(_busy)const LinearProgressIndicator(),
      FutureBuilder<_RecipientData>(future:_future,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done){
          return const Center(child:CircularProgressIndicator());
        }
        if(snapshot.hasError||!snapshot.hasData){
          return Column(children:[const Text('Unable to load recipient settings.'),
            TextButton(onPressed:_refresh,child:const Text('Retry recipients'))]);
        }
        final data=snapshot.requireData;
        return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          for(final purpose in recipientPurposes)...[
            Builder(builder:(context){
              final active=data.records.where((r)=>r.active&&r.purpose==purpose).toList();
              return Card(child:Column(children:[
                ListTile(
                  title:Text(purpose.replaceAll('_',' ')),
                  subtitle:Text(active.isEmpty?'Not configured':active.map((r)=>
                    '${r.type} · ${r.channel} · ${r.permission}').join(', '))),
                if(widget.canManage)Wrap(spacing:8,children:[
                  TextButton(onPressed:_busy?null:()=>_configure(data,purpose),
                    child:Text(active.isEmpty?'Configure':'Replace selection')),
                  if(active.isNotEmpty)
                    TextButton(onPressed:_busy?null:()=>_revoke(active.first),
                      child:const Text('Revoke')),
                ]),
              ]));
            }),
          ],
          if(data.records.any((r)=>!r.active))
            ExpansionTile(title:const Text('Historical recipients'),
              children:[for(final record in data.records.where((r)=>!r.active))
                ListTile(title:Text(record.purpose.replaceAll('_',' ')),
                  subtitle:Text('${record.type} · ${record.channel} · ${record.permission} · Inactive'))]),
        ]);
      }),
    ]);
}

class RecipientForm extends StatefulWidget {
  const RecipientForm({super.key,required this.purpose,required this.guardians});
  final String purpose;
  final List<Guardian> guardians;
  @override
  State<RecipientForm> createState()=>_RecipientFormState();
}
class _RecipientFormState extends State<RecipientForm>{
  late String _type=widget.purpose=='ATTENDANCE'?'GUARDIAN':'STUDENT';
  late String _channel=widget.purpose=='CARD'?'EMAIL':'SMS';
  String _permission='RECORDED';
  String? _guardianId;
  bool _verified=false,_authorized=false;
  @override
  Widget build(BuildContext context){
    final guardianSelected=_type=='GUARDIAN';
    return AlertDialog(
      title:Text('Configure ${widget.purpose.replaceAll('_',' ')}'),
      content:SizedBox(width:440,child:SingleChildScrollView(child:Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          InputDecorator(
            decoration:const InputDecoration(labelText:'Recipient type'),
            child:DropdownButtonHideUnderline(child:DropdownButton<String>(
              value:_type,isExpanded:true,
              items:[for(final type in widget.purpose=='ATTENDANCE'
                ? ['GUARDIAN']:['STUDENT','GUARDIAN'])
                DropdownMenuItem(value:type,child:Text(type))],
              onChanged:(value)=>setState((){
                _type=value??_type;
                _guardianId=null;
              }),
            )),
          ),
          if(guardianSelected)InputDecorator(
            decoration:const InputDecoration(labelText:'Linked guardian'),
            child:DropdownButtonHideUnderline(child:DropdownButton<String>(
              value:_guardianId,isExpanded:true,
              hint:const Text('Choose linked guardian'),
              items:[for(final guardian in widget.guardians)
                DropdownMenuItem(value:guardian.id,
                  child:Text(guardian.name,overflow:TextOverflow.ellipsis))],
              onChanged:(value)=>setState(()=>_guardianId=value),
            )),
          ),
          InputDecorator(
            decoration:const InputDecoration(labelText:'Channel'),
            child:DropdownButtonHideUnderline(child:DropdownButton<String>(
              value:_channel,isExpanded:true,
              items:[for(final channel in widget.purpose=='CARD'
                ? ['EMAIL','WHATSAPP']:['SMS'])
                DropdownMenuItem(value:channel,child:Text(channel))],
              onChanged:(value)=>setState(()=>_channel=value??_channel),
            )),
          ),
          InputDecorator(
            decoration:const InputDecoration(labelText:'Permission status'),
            child:DropdownButtonHideUnderline(child:DropdownButton<String>(
              value:_permission,isExpanded:true,
              items:[for(final permission in widget.purpose=='ATTENDANCE'
                ? ['RECORDED']:['RECORDED','NOT_REQUIRED'])
                DropdownMenuItem(value:permission,child:Text(permission))],
              onChanged:(value)=>setState(()=>_permission=value??_permission),
            )),
          ),
          CheckboxListTile(value:_verified,onChanged:(value)=>setState(()=>_verified=value??false),
            title:const Text('I verified the intended contact'),
            subtitle:const Text('Manual administrator attestation, not automatic verification.')),
          CheckboxListTile(value:_authorized,onChanged:(value)=>setState(()=>_authorized=value??false),
            title:const Text('I confirm the selected permission status'),
            subtitle:const Text('Only select NOT_REQUIRED when institute policy permits.')),
          const Text('The backend derives the destination from the current contact. '
            'No message is sent when saving.'),
        ]))),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
        FilledButton(onPressed:(!_verified||!_authorized||guardianSelected&&_guardianId==null)
          ?null:(){
            final choice=RecipientChoice(purpose:widget.purpose,type:_type,channel:_channel,
              permission:_permission,contactVerified:_verified,guardianId:_guardianId);
            final problem=choice.validate();
            if(problem!=null){
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(problem)));
              return;
            }
            Navigator.pop(context,choice);
          },child:const Text('Save selection')),
      ],
    );
  }
}
