program _513_NLP_NewWordDesk;

{
  NLP demo 513 - new word discovery desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_513_NLP_NewWordDesk.

  What the desk does: mines the review corpus for strings that behave like
  words (high cohesion, high freedom) and splits them into "already in the gold
  dictionary" and "new".  Both counts are reported, so the hit rate is a
  measurement and not a claim.

  Startup needs nlp_data\corpus\clean_sentiment_*.txt and
  nlp_data\lexicon\freq_all.txt beside the executable; every artefact is written
  next to it as <exe>_<what>.<ext>.

  Command line (same switches as the Delphi build):
    --selftest        prepare, mine, verify every claim, export CSV;
                      writes selftest.txt / newword.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     mine, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _513_NewWordForm,
  NLPDemo.Kit;

var
  AppForm: TNewWordForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 513 NewWordDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TNewWordForm, AppForm);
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
