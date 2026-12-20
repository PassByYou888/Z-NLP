{
  _588_NLP_FlowDesk - the field extraction pipeline desk.  Lazarus/FPC port of the Delphi
  VCL project S:\NLP_Demo\_588_NLP_FlowDesk (_588_DeskForm.pas + .dfm, model, engine).

  One mixed document walks five stages: segment, label, dictionary, atom, merge - plus the
  table shape at 1b and the header total against the detail sum at 5b.  Every reading of a
  field is scored and kept, so a number that loses the arbitration can still be read on the
  page with its reason.

  The pipeline is re implemented in _588_FlowEngine.pas because Z.NLP.Parse.Table and
  Z.NLP.Parse.Atom do not work under FPC 3.2.2 (see the porting KB, defect 58).

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _588_FlowEngine,
  _588_FlowDesk,
  NLPDemo.Kit;

var
  AppForm: TFlowDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 588 字段抽取流水线台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TFlowDeskForm, AppForm);
    // --selftest / --clicks / --resize=WxH / --shot=file write their artefacts and close
    AppForm.Run_Mode;
    Application.Run;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
