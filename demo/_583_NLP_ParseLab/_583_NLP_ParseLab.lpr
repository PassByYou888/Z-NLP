{
  _583_NLP_ParseLab - the parse knowledge desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_583_NLP_ParseLab (_583_ParseDeskUnit.pas + _583_ParseLabUnit.pas
  + _583_DeskForm.dfm).

  One text, four readings: fifteen atom kinds with normalised values and character
  offsets, a six field schema where a missing field says missing, a table with a per
  column semantic guess, and one user rule with every capture.

  The engine is re implemented on explicit UTF-8 code points (see _583_ParseEngine.pas
  for the measurements that made that necessary); the window keeps the source layout.

  All paths are relative to the executable: inputs are read from, and outputs written
  to, the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _583_ParseEngine,
  _583_ParseDesk,
  NLPDemo.Kit;

var
  AppForm: TParseDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 583 解析知识台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TParseDeskForm, AppForm);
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
