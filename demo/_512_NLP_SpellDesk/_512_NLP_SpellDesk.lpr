program _512_NLP_SpellDesk;

{
  NLP demo 512 - typo correction desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_512_NLP_SpellDesk.

  The program opens the evidence log, installs the crash logger, streams the
  window from _512_SpellForm.lfm and hands control to the form.  All workflow
  lives in the form and in _512_CorrectCore.

  Startup needs nlp_data\corpus\clean_sentiment_pos.txt and
  clean_sentiment_neg.txt beside the executable (the shared corpus folder in
  ..\binary), everything else is written there as <exe>_<what>.<ext>.

  Command line (same switches as the Delphi build):
    --selftest        generate, tune, correct, probe every claim, export;
                      writes selftest.txt / spell.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     correct, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _512_SpellForm,
  NLPDemo.Kit;

var
  AppForm: TSpellForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 512 SpellDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TSpellForm, AppForm);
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
