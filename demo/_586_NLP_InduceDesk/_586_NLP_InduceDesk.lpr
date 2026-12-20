{
  _586_NLP_InduceDesk - the template induction desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_586_NLP_InduceDesk (_586_DeskForm.pas + _586_DeskForm.dfm +
  _586_InduceDeskModel.pas + _586_InduceDeskEngine.pas).

  The demo teaches rule induction: from a few "text => value" positives, a few negatives
  and one landing text, the desk builds a candidate pattern, narrows the slot, re-runs
  every candidate against all positives (it must capture the same value) and all
  negatives (it must hit none), and reports the first candidate that survives - or says
  plainly that nothing did, with the best attempt next to it.

  The engine is re-implemented on explicit UTF-8 code points (see _586_InduceEngine.pas)
  because the Delphi version depends on Z.NLP.Parse.Induce, which does not compile and
  does not match correctly under FPC 3.2.2 (see the porting KB, defect #58).

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _586_InduceEngine,
  _586_InduceDesk,
  NLPDemo.Kit;

var
  AppForm: TInduceDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 586 模板归纳台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TInduceDeskForm, AppForm);
    // --selftest / --clicks / --resize=WxH / --shot=file are handled before the message
    // loop: every one of them writes its artefacts and closes the window itself.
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
