import 'package:flutter/material.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/monthly_fee_repository.dart';

class MonthlyFeePolicySection extends StatefulWidget{
  const MonthlyFeePolicySection({super.key,required this.source,required this.instituteId,
    required this.timezone,required this.isOwner,this.classId});
  final MonthlyFeeSource source;
  final String instituteId,timezone;
  final bool isOwner;
  final String? classId;
  @override
  State<MonthlyFeePolicySection> createState()=>_MonthlyFeePolicySectionState();
}
class _MonthlyFeePolicySectionState extends State<MonthlyFeePolicySection>{
  late String _month;
  late Future<MonthlyPolicy> _future;
  Future<List<PolicyVersion>>? _history;
  bool _busy=false;
  String _message='';
  int _epoch=0;
  String get _today=>billingMonth(tz.TZDateTime.now(tz.getLocation(widget.timezone)));
  @override
  void initState(){super.initState();tzdata.initializeTimeZones();_month=_today;_load();}
  void _load(){
    final epoch=++_epoch;
    _future=widget.source.policy(widget.instituteId,_month,classId:widget.classId).then((value){
      if(!mounted||epoch!=_epoch){throw StateError('Stale policy response');}
      return value;
    });
    _history=widget.isOwner?widget.source.versions(widget.instituteId,classId:widget.classId):null;
    if(mounted){setState((){});}
  }
  @override
  void didUpdateWidget(covariant MonthlyFeePolicySection old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.classId!=widget.classId||
       old.source!=widget.source||old.timezone!=widget.timezone){
      _month=_today;_message='';_load();
    }
  }
  @override
  void dispose(){_epoch++;super.dispose();}
  Future<void> _chooseMonth()async{
    final d=await showDatePicker(context:context,initialDate:DateTime.parse(_month),
      firstDate:DateTime(2000),lastDate:DateTime(2099,12,31),
      initialDatePickerMode:DatePickerMode.year);
    if(!mounted||d==null){return;}
    _month=billingMonth(d);_load();
  }
  Future<void> _save(MonthlyPolicy policy,{bool inherit=false})async{
    if(_busy||!widget.isOwner){return;}
    final data=inherit?null:await showDialog<_PolicyData>(context:context,
      builder:(_)=>_PolicyDialog(policy:policy));
    if(!mounted||(!inherit&&data==null)){return;}
    if(_month.compareTo(_today)<0){
      setState(()=>_message='Choose a current or future month for a new policy.');
      return;
    }
    final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Confirm new fee policy version'),
      content:Text('New version effective $_month. Versions cannot be backdated, edited or deleted. '
        'This will not revise existing committed obligations.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))
      ]));
    if(!mounted||accepted!=true){return;}
    setState((){_busy=true;_message='';});
    String message;
    try{
      await widget.source.save(widget.instituteId,_month,classId:widget.classId,
        inherit:inherit,enabled:data?.enabled??true,
        threshold:data?.threshold??50,reduced:data?.reduced??60);
      message='Policy version saved.';
    }catch(e){message=monthlyFeeError(e);}
    if(!mounted){return;}
    setState((){_busy=false;_message=message;});
    _load();
  }
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Divider(),
    Text(widget.classId==null?'Institute monthly fee policy':'Class monthly fee policy',
      style:Theme.of(context).textTheme.titleLarge),
    const Text('Policy applies to enrolment coverage of scheduled class days, not actual attendance.'),
    OutlinedButton(onPressed:_busy?null:_chooseMonth,child:Text('Billing month: $_month')),
    if(_message.isNotEmpty)Text(_message),
    if(_busy)const LinearProgressIndicator(),
    FutureBuilder<MonthlyPolicy>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done){
        return const Center(child:CircularProgressIndicator());
      }
      if(snapshot.hasError||!snapshot.hasData){
        return Column(children:[const Text('Unable to read fee policy.'),
          TextButton(onPressed:_load,child:const Text('Retry policy'))]);
      }
      final policy=snapshot.requireData;
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Card(child:ListTile(title:Text('Policy source: ${policy.source}'),
          subtitle:Text('Reduced fee: ${policy.enabled?'Enabled':'Disabled'}\n'
            'Threshold: ${policy.threshold}% · Reduced rate: ${policy.reduced}%\n'
            'Effective from: ${policy.effective??'System default'}'))),
        if(widget.isOwner)...[
          FilledButton(onPressed:_busy?null:()=>_save(policy),
            child:const Text('Schedule new policy')),
          if(widget.classId!=null)
            OutlinedButton(onPressed:_busy?null:()=>_save(policy,inherit:true),
              child:const Text('Restore institute inheritance')),
        ],
      ]);
    }),
    if(_history!=null)FutureBuilder<List<PolicyVersion>>(future:_history,builder:(context,snapshot){
      if(!snapshot.hasData){return const SizedBox.shrink();}
      return ExpansionTile(title:const Text('Policy history'),children:[
        if(snapshot.data!.isEmpty)const ListTile(title:Text('No configured versions')),
        for(final v in snapshot.data!)
          ListTile(title:Text(v.from),subtitle:Text(v.mode))
      ]);
    })
  ]);
}
class _PolicyData{
  const _PolicyData(this.enabled,this.threshold,this.reduced);
  final bool enabled;
  final int threshold,reduced;
}
class _PolicyDialog extends StatefulWidget{
  const _PolicyDialog({required this.policy});
  final MonthlyPolicy policy;
  @override
  State<_PolicyDialog> createState()=>_PolicyDialogState();
}
class _PolicyDialogState extends State<_PolicyDialog>{
  final _form=GlobalKey<FormState>();
  late bool _enabled=widget.policy.enabled;
  late final _threshold=TextEditingController(text:'${widget.policy.threshold}');
  late final _reduced=TextEditingController(text:'${widget.policy.reduced}');
  @override
  void dispose(){_threshold.dispose();_reduced.dispose();super.dispose();}
  String? _validate(String? v){
    final n=int.tryParse(v?.trim()??'');
    return n==null||n<0||n>100?'Enter a whole number from 0 to 100.':null;
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('Configure fee policy'),
    content:SizedBox(width:420,child:Form(key:_form,child:Column(
      mainAxisSize:MainAxisSize.min,children:[
        SwitchListTile(title:const Text('Reduced fee enabled'),value:_enabled,
          onChanged:(v)=>setState(()=>_enabled=v)),
        TextFormField(controller:_threshold,validator:_validate,
          keyboardType:TextInputType.number,
          decoration:const InputDecoration(labelText:'Full-fee threshold (%)')),
        TextFormField(controller:_reduced,validator:_validate,
          keyboardType:TextInputType.number,
          decoration:const InputDecoration(labelText:'Reduced fee rate (%)')),
        const Text('More than the threshold pays 100%; positive coverage at or below '
          'the threshold pays the reduced rate, when enabled.'),
      ]))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(!_form.currentState!.validate()){return;}
        Navigator.pop(context,_PolicyData(_enabled,
          int.parse(_threshold.text.trim()),int.parse(_reduced.text.trim())));
      },child:const Text('Continue')),
    ]);
}
