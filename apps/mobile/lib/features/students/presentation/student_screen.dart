import '../../payments/data/monthly_fee_repository.dart';
import '../../payments/presentation/monthly_fee_preview_section.dart';
import '../../classes/data/class_repository.dart';
import '../../enrolments/data/enrolment_repository.dart';
import '../../enrolments/presentation/student_enrolment_section.dart';
import '../data/recipient_repository.dart';
import 'recipient_section.dart';
import '../data/guardian_repository.dart';
import 'guardian_section.dart';
import 'package:flutter/material.dart';
import '../data/student_repository.dart';

class StudentScreen extends StatefulWidget {
  const StudentScreen({super.key,required this.source,required this.instituteId,required this.isOwner,this.guardianSource,this.recipientSource,this.enrolmentSource,this.classSource,
    this.timezone='Asia/Colombo',this.monthlyFeeSource});
  final MonthlyFeeSource? monthlyFeeSource;
  final EnrolmentSource? enrolmentSource;
  final ClassSource? classSource;
  final String timezone;
  final RecipientSource? recipientSource;
  final GuardianSource? guardianSource;
  final StudentSource source;
  final String instituteId;
  final bool isOwner;
  @override
  State<StudentScreen> createState()=>_StudentScreenState();
}
class _StudentScreenState extends State<StudentScreen> {
  late Future<StudentPage> _future;
  final _search=TextEditingController();
  String _status='ACTIVE',_message='';
  String? _cursor;
  final _items=<Student>[];
  Student? _selected;
  bool _busy=false,_loadingMore=false;
  int _generation=0;
  @override
  void initState(){super.initState();_reload();}
  @override
  void dispose(){_generation++;_search.dispose();super.dispose();}
  @override
  void didUpdateWidget(covariant StudentScreen old) {
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.source!=widget.source){
      _items.clear();_selected=null;_message='';_reload();
    }
  }
  void _reload(){
    final generation=++_generation;
    _cursor=null;_items.clear();
    _future=widget.source.directory(widget.instituteId,search:_search.text.trim(),status:_status)
      .then((v) {if(!mounted||generation!=_generation) throw StateError('Stale student directory');
        _items.addAll(v.items);_cursor=v.next;return v;});
    if(mounted)setState((){});
  }
  Future<void> _more() async {
    if(_loadingMore||_cursor==null)return;
    final generation=_generation,cursor=_cursor;
    setState(()=>_loadingMore=true);
    try {
      final p=await widget.source.directory(widget.instituteId,search:_search.text.trim(),
        status:_status,after:cursor);
      if(!mounted||generation!=_generation)return;
      setState((){_items.addAll(p.items);_cursor=p.more?p.next:null;_message='';});
    }catch(_){if(mounted&&generation==_generation)setState(()=>_message='Unable to load more students. Retry.');}
    finally{if(mounted&&generation==_generation)setState(()=>_loadingMore=false);}
  }
  Future<void> _mutate(Future<String> Function() action) async {
    if(_busy)return;
    setState((){_busy=true;_message='';});
    String message;
    try{message=await action();}catch(e){message=studentError(e);}
    if(!mounted)return;
    setState((){_busy=false;_selected=null;_message=message;});
    _reload();
  }
  Future<void> _form([Student? student]) async {
    if(_busy)return;
    final result=await showDialog<_StudentInput>(context:context,
      builder:(_)=>StudentForm(student:student));
    if(!mounted||result==null||_busy)return;
    if(student!=null){
      await _mutate(() async {
        final duplicate=await widget.source.update(widget.instituteId,student.id,result.student);
        return duplicate?'Student updated. Possible duplicate contact/name; review records.':'Student updated.';
      });
    }else{
      await _mutate(() async {
        final response=await widget.source.register(widget.instituteId,result.student,result.guardian!);
        return 'Student registered.${response.duplicate?' Possible duplicate detected.':''} '
          'Missing notification purposes: ${response.missing.join(', ')}. '
          'Configure recipients separately before notifications.';
      });
    }
  }
  Future<void> _archive(Student student) async {
    if(!widget.isOwner||_busy)return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Archive student?'),
      content:const Text('Revoke notification recipients, resolve guardian links and end current/future enrolments first. History remains.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Archive'))]));
    if(!mounted||yes!=true)return;
    await _mutate(() async{await widget.source.archive(widget.instituteId,student.id);return 'Student archived.';});
  }
  @override
  Widget build(BuildContext context)=>Center(child:ConstrainedBox(
    constraints:const BoxConstraints(maxWidth:900),
    child:ListView(padding:const EdgeInsets.all(16),children:[
      Row(children:[Expanded(child:Text(_selected==null?'Students':'Student details',
        style:Theme.of(context).textTheme.headlineSmall)),
        IconButton(tooltip:'Refresh students',onPressed:_busy?null:_reload,icon:const Icon(Icons.refresh))]),
      if(_message.isNotEmpty)Text(_message),
      if(_busy)const LinearProgressIndicator(),
      if(_selected case final student?) ...[
        TextButton.icon(onPressed:()=>setState(()=>_selected=null),
          icon:const Icon(Icons.arrow_back),label:const Text('Back to students')),
        Text(student.name,style:Theme.of(context).textTheme.titleLarge),
        for(final item in {'Code':student.code,'Phone':student.phone,'Email':student.email,
          'Primary guardian':student.primaryGuardian??'Not configured',
          'Active guardians':'${student.guardianCount}',
          'Current classes':'${student.currentClassCount}',
          'Upcoming classes':'${student.upcomingClassCount}',
          'Status':student.active?'Active':'Archived'}.entries)
          ListTile(title:Text(item.key),subtitle:Text(item.value.isEmpty?'Not provided':item.value)),
        if(student.duplicate) const Text('Possible duplicate name or contact — review other records.'),
        if(student.purposes==null)
          const Text('Recipient status unavailable for your permissions.')
        else Text('Configured notifications: ${student.purposes!.isEmpty?'None':student.purposes!.join(', ')}'),
        if(student.active) FilledButton(onPressed:_busy?null:()=>_form(student),child:const Text('Edit student')),
        if(student.active&&widget.isOwner)
          OutlinedButton(onPressed:_busy?null:()=>_archive(student),child:const Text('Archive student')),
        if(widget.monthlyFeeSource!=null&&widget.classSource!=null)
          MonthlyFeePreviewSection(key:ValueKey('preview-${student.id}'),
            source:widget.monthlyFeeSource!,classes:widget.classSource!,
            instituteId:widget.instituteId,studentId:student.id,timezone:widget.timezone),
        if(widget.enrolmentSource!=null&&widget.classSource!=null)
          StudentEnrolmentSection(key:ValueKey('enrolments-${student.id}'),
            source:widget.enrolmentSource!,classes:widget.classSource!,
            instituteId:widget.instituteId,studentId:student.id,
            timezone:widget.timezone,canManage:student.active&&!_busy),
        if(widget.guardianSource!=null)
          GuardianSection(key:ValueKey('guardians-${student.id}'),source:widget.guardianSource!,
            instituteId:widget.instituteId,studentId:student.id,
            canManage:student.active&&!_busy,isOwner:widget.isOwner,
            onChanged:()=>_reload()),
        if(widget.recipientSource!=null&&widget.guardianSource!=null)
          RecipientSection(key:ValueKey('recipients-${student.id}'),
            source:widget.recipientSource!,guardians:widget.guardianSource!,
            instituteId:widget.instituteId,studentId:student.id,
            canManage:student.active&&!_busy),
      ] else ...[
        FilledButton.icon(onPressed:_busy?null:()=>_form(),icon:const Icon(Icons.add),
          label:const Text('Register student')),
        const SizedBox(height:8),
        TextField(controller:_search,decoration:InputDecoration(labelText:'Search students',
          suffixIcon:IconButton(tooltip:'Apply search',icon:const Icon(Icons.search),onPressed:_reload)),
          onSubmitted:(_)=>_reload()),
        Wrap(spacing:8,children:[
          for(final item in ['ACTIVE','ARCHIVED','ALL'])
            ChoiceChip(label:Text(item),selected:_status==item,
              onSelected:(_){setState(()=>_status=item);_reload();}),
        ]),
        FutureBuilder<StudentPage>(future:_future,builder:(context,snapshot){
          if(snapshot.connectionState!=ConnectionState.done) return const Center(child:CircularProgressIndicator());
          if(snapshot.hasError) {
            return Column(children:[const Text('Unable to load students.'),
              TextButton(onPressed:_reload,child:const Text('Retry'))]);
          }
          return Column(children:[
            if(_items.isEmpty)const Text('No students found.'),
            for(final student in _items)
              Card(child:ListTile(
                leading:const Icon(Icons.person_outline),
                title:Text(student.name),
                subtitle:Text('${student.code} · ${student.active?'Active':'Archived'}'
                  '\nGuardians: ${student.guardianCount}'
                  '\nClasses: ${student.currentClassCount} current · ${student.upcomingClassCount} upcoming'
                  '${student.duplicate?' · Possible duplicate':''}'),
                trailing:const Icon(Icons.chevron_right),
                onTap:()=>setState(()=>_selected=student))),
            if(snapshot.data!.more||_cursor!=null)
              TextButton(onPressed:_loadingMore?null:_more,
                child:Text(_loadingMore?'Loading...':'Load more students')),
          ]);
        }),
      ],
    ])));
}
class _StudentInput {
  const _StudentInput(this.student,this.guardian);
  final StudentDetails student;
  final GuardianDetails? guardian;
}
class StudentForm extends StatefulWidget {
  const StudentForm({super.key,this.student});
  final Student? student;
  @override
  State<StudentForm> createState()=>_StudentFormState();
}
class _StudentFormState extends State<StudentForm> {
  final _form=GlobalKey<FormState>();
  late final _code=TextEditingController(text:widget.student?.code);
  late final _name=TextEditingController(text:widget.student?.name);
  late final _phone=TextEditingController(text:widget.student?.phone);
  late final _email=TextEditingController(text:widget.student?.email);
  final _guardianName=TextEditingController(),_guardianPhone=TextEditingController();
  final _guardianEmail=TextEditingController(),_relationship=TextEditingController(text:'Parent');
  @override
  void dispose(){
    for(final c in [_code,_name,_phone,_email,_guardianName,_guardianPhone,_guardianEmail,_relationship]){c.dispose();}
    super.dispose();
  }
  String? _required(String? v,int max) {
    final n=(v??'').trim().runes.length;
    return n<1||n>max?'Enter 1–$max characters.':null;
  }
  Widget _field(TextEditingController c,String title,{String? Function(String?)? validate,
    TextInputType? keyboard})=>Padding(padding:const EdgeInsets.only(bottom:10),
    child:TextFormField(controller:c,decoration:InputDecoration(labelText:title),
      keyboardType:keyboard,validator:validate));
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text(widget.student==null?'Register student':'Edit student'),
    content:SizedBox(width:460,child:SingleChildScrollView(child:Form(key:_form,child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _field(_code,'Student code *',validate:(v)=>_required(v,50)),
        _field(_name,'Student name *',validate:(v)=>_required(v,200)),
        _field(_phone,'Student phone (optional)',keyboard:TextInputType.phone,
          validate:(v)=>validPhone(v??'')?null:'Invalid student phone.'),
        _field(_email,'Student email (optional)',keyboard:TextInputType.emailAddress,
          validate:(v)=>validEmail(v??'')?null:'Invalid student email.'),
        if(widget.student==null) ...[
          const Divider(),const Text('Primary guardian (required)'),
          _field(_guardianName,'Guardian name *',validate:(v)=>_required(v,200)),
          _field(_guardianPhone,'Guardian phone *',keyboard:TextInputType.phone,
            validate:(v)=>validPhone(v??'',required:true)?null:'Valid guardian phone required.'),
          _field(_guardianEmail,'Guardian email (optional)',keyboard:TextInputType.emailAddress,
            validate:(v)=>validEmail(v??'')?null:'Invalid guardian email.'),
          _field(_relationship,'Relationship *',validate:(v)=>_required(v,100)),
          const Text('No notification recipients will be selected automatically. '
            'A separate explicit permission and contact verification workflow is required.'),
        ]else const Text('Contact changes may be blocked until active recipient selections are revoked.'),
      ])))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(!_form.currentState!.validate())return;
        Navigator.pop(context,_StudentInput(StudentDetails(_code.text,_name.text,_phone.text,_email.text),
          widget.student!=null?null:GuardianDetails(_guardianName.text,_guardianPhone.text,
            _guardianEmail.text,_relationship.text)));
      },child:Text(widget.student==null?'Register':'Save')),
    ]);
}
