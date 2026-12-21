import '../../attendance/data/attendance_correction_repository.dart';
import '../../attendance/data/attendance_correction_intent_store.dart';
import '../../attendance/data/session_finalization_repository.dart';
import '../../attendance/data/manual_attendance_repository.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../classes/data/class_repository.dart';
import '../../classes/data/session_repository.dart';
import '../data/card_validation_repository.dart';
import '../../attendance/data/qr_attendance_repository.dart';
import '../../attendance/data/session_attendance_register_repository.dart';
import '../../attendance/presentation/session_attendance_register_screen.dart';

bool get cameraScanSupported => kIsWeb ||
    defaultTargetPlatform==TargetPlatform.android ||
    defaultTargetPlatform==TargetPlatform.iOS ||
    defaultTargetPlatform==TargetPlatform.macOS;

/// QR preview and explicit atomic server-side attendance recording; no notifications.
class QrSessionScanScreen extends StatefulWidget{
  const QrSessionScanScreen({super.key,required this.instituteId,
    required this.timezone,required this.classSource,required this.sessionSource,
    required this.validationSource,required this.attendanceSource,
    required this.accountId,this.registerSource,this.manualSource,
    this.finalizationSource,this.correctionSource,this.correctionStore});
  final String instituteId,timezone,accountId;
  final ClassSource classSource;
  final SessionRepository sessionSource;
  final CardValidationSource validationSource;
  final QrAttendanceSource attendanceSource;
  final SessionAttendanceRegisterSource? registerSource;
  final ManualAttendanceSource? manualSource;
  final SessionFinalizationSource? finalizationSource;
  final AttendanceCorrectionSource? correctionSource;
  final AttendanceCorrectionIntentStore? correctionStore;
  @override State<QrSessionScanScreen> createState()=>_QrSessionScanScreenState();
}
class _QrSessionScanScreenState extends State<QrSessionScanScreen>
    with WidgetsBindingObserver{
  List<ClassRecord> _classes=[];
  List<ClassSession> _sessions=[];
  String? _classId,_sessionId,_message;
  CardValidationResult? _result;
  QrAttendanceResult? _attendance;
  bool _recordMode=false,_confirming=false;
  bool _loading=true,_scanning=false,_validating=false;
  int _epoch=0;
  late final MobileScannerController _camera=MobileScannerController(
    autoStart:false,formats:[BarcodeFormat.qrCode],
    detectionSpeed:DetectionSpeed.noDuplicates);
  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    tzdata.initializeTimeZones();
    _refreshClasses();
  }
  @override void didUpdateWidget(covariant QrSessionScanScreen old){
    super.didUpdateWidget(old);
    if(old.instituteId!=widget.instituteId||old.accountId!=widget.accountId||
       old.classSource!=widget.classSource||old.sessionSource!=widget.sessionSource||
       old.validationSource!=widget.validationSource||
       old.attendanceSource!=widget.attendanceSource||
       old.registerSource!=widget.registerSource||
       old.manualSource!=widget.manualSource||
       old.finalizationSource!=widget.finalizationSource||
       old.correctionSource!=widget.correctionSource||
       old.correctionStore!=widget.correctionStore){
      _reset();
      _refreshClasses();
    }
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state!=AppLifecycleState.resumed){
      _epoch++;
      _stop();
      if(mounted){setState((){
        _result=null;_attendance=null;
        _message=_validating&&_recordMode
          ? 'Check-in outcome unknown after app interruption. Check the session register.'
          : null;
        _validating=false;
      });}
    }
  }
  @override void dispose(){
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }
  void _reset(){
    _epoch++;
    _stop();
    _result=null;_attendance=null;_recordMode=false;
    _message=null;_classId=null;_sessionId=null;
    _sessions=[];_classes=[];_validating=false;
  }
  void _stop(){
    if(mounted&&_scanning){setState(()=>_scanning=false);}
    unawaited(_camera.stop().catchError((Object _) {}));
  }
  Future<void> _refreshClasses()async{
    _stop();
    final epoch=++_epoch;
    setState((){
      _loading=true;_result=null;_attendance=null;_recordMode=false;
      _message=null;_scanning=false;
      _classId=null;_sessionId=null;_sessions=[];_classes=[];
    });
    try{
      final loaded=await widget.classSource.load(widget.instituteId);
      if(!mounted||epoch!=_epoch){return;}
      setState(()=>_classes=loaded.where((c)=>!c.archived).toList());
    }catch(_){
      if(mounted&&epoch==_epoch){
        setState(()=>_message='Classes unavailable. Check connection and permission.');
      }
    }finally{
      if(mounted&&epoch==_epoch){setState(()=>_loading=false);}
    }
  }
  Future<void> _chooseClass(String? value)async{
    final epoch=++_epoch;
    _stop();
    setState((){
      _classId=value;_sessionId=null;_sessions=[];
      _result=null;_attendance=null;_recordMode=false;_message=null;
      _loading=value!=null;
    });
    if(value==null){return;}
    try{
      final sessions=await widget.sessionSource.load(widget.instituteId,value);
      if(!mounted||epoch!=_epoch||_classId!=value){return;}
      setState(()=>_sessions=sessions);
    }catch(_){
      if(mounted&&epoch==_epoch){
        setState(()=>_message='Sessions unavailable. Refresh and select again.');
      }
    }finally{
      if(mounted&&epoch==_epoch){setState(()=>_loading=false);}
    }
  }
  void _chooseSession(String? value){
    _epoch++;
    _stop();
    setState((){
      _sessionId=value;_result=null;_attendance=null;
      _recordMode=false;_message=null;_validating=false;
    });
  }
  Future<void> _start()async{
    if(_scanning||_validating||_confirming||_loading||_classId==null||_sessionId==null||
       !cameraScanSupported){return;}
    final epoch=_epoch;
    final classId=_classId,sessionId=_sessionId;
    if(_recordMode){
      setState(()=>_confirming=true);
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>
        AlertDialog(
          title:const Text('Record QR attendance?'),
          content:const Text('The next valid QR scan will request an atomic '
            'Present record for the selected class and session. '
            'Only physically present students should be checked in. '
            'The server may reject scans outside its check-in window.'),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(ctx,false),
              child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),
              child:const Text('Confirm and scan')),
          ],
        ));
      if(!mounted){return;}
      setState(()=>_confirming=false);
      if(confirmed!=true||epoch!=_epoch||
         classId!=_classId||sessionId!=_sessionId){return;}
    }
    setState((){
      _scanning=true;_result=null;_attendance=null;_message=null;
    });
    try{await _camera.start();}
    catch(_){
      if(mounted&&_scanning){
        setState((){
          _scanning=false;
          _message='Camera unavailable or permission denied. Enable camera access.';
        });
      }
    }
  }
  void _detected(BarcodeCapture capture){
    if(!_scanning||_validating||_classId==null||_sessionId==null){return;}
    final raw=capture.barcodes.where((b)=>b.format==BarcodeFormat.qrCode)
      .map((b)=>b.rawValue).whereType<String>().firstOrNull;
    if(raw==null){return;}
    _validate(raw);
  }
  Future<void> _validate(String raw)async{
    if(_validating||!_scanning||_classId==null||_sessionId==null){return;}
    final epoch=++_epoch;
    final institute=widget.instituteId,classId=_classId!,sessionId=_sessionId!;
    final account=widget.accountId;
    // Camera is hidden immediately; token is only a transient local argument.
    setState((){
      _scanning=false;_validating=true;_result=null;_attendance=null;_message=null;
    });
    unawaited(_camera.stop().catchError((Object _) {}));
    final recording=_recordMode;
    try{
      if(recording){
        final value=await widget.attendanceSource.record(
          institute,classId,sessionId,raw);
        if(!mounted||epoch!=_epoch||institute!=widget.instituteId||
           account!=widget.accountId||classId!=_classId||
           sessionId!=_sessionId){return;}
        setState((){
          _attendance=value;
          _message=qrAttendanceMessage(value);
        });
      }else{
        final value=await widget.validationSource.validate(
          institute,classId,sessionId,raw);
        if(!mounted||epoch!=_epoch||institute!=widget.instituteId||
           account!=widget.accountId||classId!=_classId||
           sessionId!=_sessionId){return;}
        setState((){
          _result=value;_message=cardValidationMessage(value.status);
        });
      }
    }catch(e){
      if(mounted&&epoch==_epoch){
        setState(()=>_message=recording
          ? qrAttendanceFailure(e) : cardValidationFailure(e));
      }
    }finally{
      if(mounted&&epoch==_epoch){setState(()=>_validating=false);}
    }
  }
  String _sessionLabel(ClassSession session){
    final local=tz.TZDateTime.from(session.start,tz.getLocation(widget.timezone));
    return '${DateFormat('yyyy-MM-dd HH:mm').format(local)} · ${session.status}'
      '${session.finalised?' · Finalised':''}';
  }
  @override Widget build(BuildContext context){
    final selected=_sessions.where((s)=>s.id==_sessionId).firstOrNull;
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:760),
      child:ListView(padding:const EdgeInsets.all(16),children:[
        Text('QR attendance',style:Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height:8),
        const Text('Choose validation preview or explicit attendance recording. '
          'Preview does not write attendance. Only a server-confirmed '
          'RECORDED / ALREADY_MARKED response can show Present.'),
        if(_loading||_validating)const LinearProgressIndicator(),
        Row(children:[
          Expanded(child:DropdownButton<String>(
            hint:const Text('Select class'),
            key:ValueKey('scan-class-$_classId'),
            value:_classId,isExpanded:true,
            items:[for(final c in _classes)DropdownMenuItem(
              value:c.id,child:Text('${c.details.code} · ${c.details.name}',
                overflow:TextOverflow.ellipsis))],
            onChanged:_loading||_validating||_confirming?null:_chooseClass)),
          IconButton(onPressed:_loading||_validating?null:_refreshClasses,
            icon:const Icon(Icons.refresh),tooltip:'Refresh classes'),
        ]),
        const SizedBox(height:12),
        DropdownButton<String>(
          hint:const Text('Select dated session'),
          key:ValueKey('scan-session-$_classId-$_sessionId'),
          value:_sessionId,isExpanded:true,
          items:[for(final s in _sessions)DropdownMenuItem(
            value:s.id,child:Text(_sessionLabel(s),overflow:TextOverflow.ellipsis))],
          onChanged:_loading||_validating||_confirming||_classId==null?null:_chooseSession),
        if(selected!=null&&selected.status!='SCHEDULED'&&selected.status!='COMPLETED')
          const Text('This session may not be eligible for validation. Server rules apply.'),
        if(_sessionId!=null && _classId!=null && widget.registerSource!=null)
          OutlinedButton.icon(
            key:const ValueKey('open-session-register'),
            onPressed:_validating||_loading||_confirming||_scanning?null:(){
              final classRecord=_classes.where((c)=>c.id==_classId).firstOrNull;
              final sessionRecord=_sessions.where((s)=>s.id==_sessionId).firstOrNull;
              if(classRecord==null||sessionRecord==null){return;}
              Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>
                SessionAttendanceRegisterScreen(
                  source:widget.registerSource!,
                  manualSource:widget.manualSource,
                  finalizationSource:widget.finalizationSource,
                  correctionSource:widget.correctionSource,
                  correctionStore:widget.correctionStore,
                  instituteId:widget.instituteId,
                  classId:classRecord.id,
                  sessionId:sessionRecord.id,
                  classLabel:'${classRecord.details.code} · ${classRecord.details.name}',
                  sessionLabel:_sessionLabel(sessionRecord),
                  accountId:widget.accountId,
                )));
            },
            icon:const Icon(Icons.fact_check_outlined),
            label:const Text('View session register'),
          ),
        const SizedBox(height:12),
        SwitchListTile(
          title:const Text('Record attendance on next scan'),
          subtitle:const Text('Off = eligibility preview only. Turn on for '
            'atomic Present recording after confirmation.'),
          value:_recordMode,
          onChanged:_loading||_validating||_scanning||_confirming||_sessionId==null?null:(value){
            setState((){
              _recordMode=value;_result=null;_attendance=null;_message=null;
            });
          },
        ),
        const SizedBox(height:12),
        if(!cameraScanSupported)
          const Text('Camera QR scanning is not supported on Windows/Linux desktop. '
            'Use Android, iOS, macOS or supported web browser.'),
        if(cameraScanSupported&&_classId!=null&&_sessionId!=null)...[
          if(_scanning)SizedBox(height:300,
            child:MobileScanner(controller:_camera,onDetect:_detected))
          else FilledButton.icon(onPressed:_loading||_validating||_confirming?null:_start,
            icon:const Icon(Icons.qr_code_scanner),
            label:Text(_recordMode?'Scan and record Present':'Start QR preview')),
          if(_scanning)TextButton(onPressed:_stop,child:const Text('Cancel scan')),
        ],
        if(_message!=null)Padding(padding:const EdgeInsets.only(top:12),
          child:Text(_message!,key:const ValueKey('scan-status'))),
        if(_attendance?.confirmed==true)Card(
          key:const ValueKey('attendance-confirmed'),
          child:ListTile(
            leading:const Icon(Icons.fact_check_outlined),
            title:Text('${_attendance!.studentCode} · ${_attendance!.studentName}'),
            subtitle:Text('${_attendance!.status == 'RECORDED' ? 'Present recorded' : 'Already marked'} '
              '· Method: ${_attendance!.method} · Time: ${_attendance!.recordedAt}'),
          ),
        ),
        if(_result?.valid==true)Card(child:ListTile(
          leading:const Icon(Icons.verified_outlined),
          title:Text('${_result!.studentCode} · ${_result!.studentName}'),
          subtitle:Text('Eligible for session ${_result!.sessionDate}. '
            'Today: ${_result!.sessionIsToday==true?'Yes':'No'}. '
            'Attendance NOT recorded.'),
        )),
        if(_result!=null||_attendance!=null||_message!=null)
          TextButton(onPressed:_loading||_validating?null:(){
            setState((){_result=null;_attendance=null;_message=null;});
          },child:const Text('Clear result')),
      ])));
  }
}
