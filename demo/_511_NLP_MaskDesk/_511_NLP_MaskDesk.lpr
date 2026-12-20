program _511_NLP_MaskDesk;

{
  NLP demo 511 - personal data desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_511_NLP_MaskDesk.

  The program opens the evidence log, installs the crash logger, streams the
  window from _511_MaskForm.lfm and hands control to the form.  All workflow
  lives in the form and in _511_MaskCore.

  Command line (same switches as the Delphi build):
    --selftest        generate, mask, probe recall / over-mask / decoys, export;
                      writes selftest.txt / mask.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     generate, mask, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _511_MaskForm,
  NLPDemo.Kit;

var
  AppForm: TMaskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 511 MaskDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TMaskForm, AppForm);
  try
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Halt(1);
      end;
  end;
  EvidenceFinish;
end.
