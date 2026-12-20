program _503_NLP_SearchDesk;

{
  NLP demo 503 - search desk.  Lazarus/FPC port of the Delphi VCL project.

  The program opens the evidence log, installs the crash logger, streams the
  window from _503_SearchForm.lfm and hands control to the form.  All workflow
  lives in the form and in _503_SearchCore.

  Command line (same switches as the Delphi build):
    --selftest        build, load, query, reload-verify; writes selftest.txt /
                      search.csv / preview.png / screen.png, exit non-zero on a
                      failed check
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     build, search, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _503_SearchForm,
  NLPDemo.Kit;

var
  AppForm: TSearchForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 503 SearchDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TSearchForm, AppForm);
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
