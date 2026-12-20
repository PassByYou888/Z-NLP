program _506_NLP_BriefDesk;

{
  NLP demo 506 - long text briefing desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_506_NLP_BriefDesk, rebuilt around the shared Kit.

  The program opens the evidence log, installs the crash logger, streams the
  window from _506_BriefForm.lfm and hands control to the form.  All workflow
  lives in the form and in _506_BriefCore.

  Command line (same switches as the Delphi build):
    --selftest        load the long reviews, brief them, export; writes
                      selftest.txt / brief.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     load, brief, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _506_BriefForm,
  NLPDemo.Kit;

var
  AppForm: TBriefForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 506 BriefDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TBriefForm, AppForm);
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
