{
  _585_NLP_ArbDesk - the candidate arbitration desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_585_NLP_ArbDesk (_585_DeskForm.pas + _585_DeskForm.dfm +
  _585_ArbDeskModel.pas + _585_ArbDeskEngine.pas).

  One text, four rules (atoms, shapes, validation, arbitration): a rule proposes, the
  resolver decides, and a proposal that loses keeps the reason it lost.  The four switches
  the Delphi model hard coded to True are controls here, so each claim can be tried.

  The engine is re implemented on explicit UTF-8 code points (see _585_ArbEngine.pas); the
  window keeps the source layout and the six button command strip.

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _585_ArbEngine,
  _585_ArbDesk,
  NLPDemo.Kit;

var
  AppForm: TArbDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 585 候选仲裁台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TArbDeskForm, AppForm);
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
