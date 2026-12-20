program _515_NLP_EvalDesk;

{
  NLP demo 515 - search evaluation bench.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_515_NLP_EvalDesk.

  Builds the 2,500 document review index (1,250 per corpus file), then grades the
  ranker against a query set generated from the frequency table: every query is a
  word that occurs in 3..30 documents, and relevance is literal containment.  The
  desk reports precision@5, recall@10, MRR and coverage.

  Startup needs nlp_data\{corpus\clean_sentiment_*.txt, lexicon\freq_all.txt,
  lexicon\stopwords_all.txt} beside the executable; every artefact is written next
  to it as <exe>_<what>.<ext>.

  Command line:
    --selftest        build, grade, verify every claim, export CSV
    --clicks          press every button for real
    --shot=<file>     build, grade, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _515_EvalForm,
  NLPDemo.Kit;

var
  AppForm: TEvalForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 515 EvalDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TEvalForm, AppForm);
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
